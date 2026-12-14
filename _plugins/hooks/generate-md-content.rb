require "nokogiri"
require "reverse_markdown"
require "json"
require "yaml"
require "fileutils"
require "pathname"

require_relative "../../tools/modules/globals"
require_relative "../../tools/modules/file-utilities"

module McpExport
  DEFAULTS = {
    "enabled"      => false,
    "output_dir"   => "doc-md",  # folder in the project root; copied to _site as well
    "selector"     => "main",   # content wrapper in the rendered DOM
    "wait"         => 1.5,      # extra seconds after load/idle (late JS)
    "timeout"      => 30,
    "no_sandbox"   => true,     # needed in Docker/CI
    "browser_path" => nil,      # e.g. /Applications/Chromium.app/Contents/MacOS/Chromium
    "remove"       => ["nav", "script", "style", "noscript", "template",
                       "iframe", "svg", "button", "[hidden]", ".no-mcp"]
  }.freeze

  INDEX_FILE      = "mcp-index.json"
  BASE_URL_KEY    = "DEPLOY_PROD_BASE_URL"
  FRONT_MATTER_RE = /\A(---[ \t]*\r?\n.*?\r?\n?)^(?:---|\.\.\.)[ \t]*$\r?\n?/m
  INVISIBLE_RE    = /[\u200B\u200C\u200D\u2060\uFEFF]/
  CODE_SPLIT_RE   = /(```.*?```|`[^`\n]+`)/m

  module_function

  # Accepts both `mcp_export: true` and a hash with options
  def settings(site)
    raw  = site.config["mcp_export"]
    user = raw.is_a?(Hash) ? raw : { "enabled" => raw == true }
    DEFAULTS.merge(user)
  end

  # MCP_EXPORT env var wins over _config.yml, so you can do:
  #   MCP_EXPORT=true  bundle exec jekyll build
  #   MCP_EXPORT=false bundle exec jekyll serve
  def enabled?(cfg)
    env = ENV["MCP_EXPORT"].to_s.strip.downcase
    return %w[1 true yes on].include?(env) unless env.empty?
    cfg["enabled"] == true
  end

  # Output folder name: a single relative folder, never empty or escaping the project
  def output_dir(cfg)
    dir = cfg["output_dir"].to_s.strip.gsub(%r{\A/+|/+\z}, "")
    dir = DEFAULTS["output_dir"] if dir.empty? || dir.split("/").include?("..")
    dir
  end

  # Reads a variable from the real environment first, then from <project root>/.env
  def env_value(site, key)
    value = ENV[key].to_s.strip
    return value unless value.empty?

    env_file = File.join(site.source, ".env")
    return "" unless File.file?(env_file)

    File.foreach(env_file, encoding: "bom|utf-8") do |line|
      match = line.match(/\A\s*(?:export\s+)?#{Regexp.escape(key)}\s*=(.*)/)
      next unless match

      raw    = match[1].strip
      quoted = raw.match(/\A(["'])(.*?)\1/)
      value  = quoted ? quoted[2] : raw.sub(/(\A|\s+)#.*\z/, "")
    end
    value.strip
  end

  # Base for url and md_url, always ending in "/"
  def prod_base_url(site)
    url = env_value(site, BASE_URL_KEY)
    if url.empty?
      url = "#{site.config['url']}#{site.config['baseurl']}"
      Jekyll.logger.warn "Markdown export:", "#{BASE_URL_KEY} not set, using '#{url}' for url and md_url"
    end
    url.end_with?("/") ? url : "#{url}/"
  end

  # Reads the item's OWN front matter (values from _config.yml `defaults:`
  # are ignored). Returns:
  #   nil        -> no source file, no front matter, or no `permalink` key
  #   String     -> the permalink value (may be "" if the key is empty)
  def front_matter_permalink(site, item)
    path = item.respond_to?(:path) ? item.path.to_s : ""
    return nil if path.empty?

    full = Pathname.new(path).absolute? ? path : site.in_source_dir(path)
    return nil unless File.file?(full)

    content = File.read(full, mode: "rb").force_encoding("UTF-8").scrub("")
    content = content.sub(/\A\uFEFF/, "")   # tolerate a BOM

    match = content.match(FRONT_MATTER_RE)
    return nil unless match

    fm_text = match[1]
    begin
      data = YAML.safe_load(
        fm_text,
        permitted_classes: [Date, Time, Symbol],
        aliases: true
      )
      return nil unless data.is_a?(Hash) && data.key?("permalink")
      data["permalink"].to_s.strip
    rescue StandardError
      # YAML we can't parse strictly: fall back to a line check
      line = fm_text[/^permalink[ \t]*:[ \t]*(.*)$/, 1]
      line.nil? ? nil : line.strip.gsub(/\A["']|["']\z/, "")
    end
  rescue StandardError
    nil
  end

  # "/integrations/algolia/" -> "_integrations_algolia_.md"
  def md_filename(permalink)
    permalink.to_s.gsub("/", "_") + ".md"
  end

  # Items that are rendered HTML and not opted out via `mcp: false`
  def candidate?(item)
    item.respond_to?(:output) && item.output &&
      item.output_ext == ".html" && item.data["mcp"] != false
  end

  def start_server(site)
    server = WEBrick::HTTPServer.new(
      Port: 0, BindAddress: "127.0.0.1",
      Logger: WEBrick::Log.new(File::NULL), AccessLog: []
    )
    mount = site.config["baseurl"].to_s
    mount = "/" if mount.empty?
    server.mount(mount, WEBrick::HTTPServlet::FileHandler, site.dest)
    Thread.new { server.start }
    [server, server.listeners.first.addr[1]]
  end

  def build_browser(cfg)
    opts = { timeout: cfg["timeout"], process_timeout: 60, headless: true }
    opts[:browser_path] = cfg["browser_path"] if cfg["browser_path"]
    opts[:browser_options] = { "no-sandbox" => nil } if cfg["no_sandbox"]
    Ferrum::Browser.new(**opts)
  end

  # Poll a block until it returns truthy or the timeout expires
  def poll(timeout, interval = 0.1)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout.to_f
    loop do
      return true if yield
      return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep interval
    end
  rescue StandardError
    false
  end

  # Works across Ferrum versions, whose network-idle API differs
  def wait_until_ready(page, cfg)
    net = page.network

    if net.respond_to?(:wait_for_idle)
      begin
        net.wait_for_idle(timeout: cfg["timeout"])
      rescue Ferrum::TimeoutError, ArgumentError
        # some pages never go idle (polling, analytics); take what we have
      end
    elsif net.respond_to?(:idle?)
      poll(cfg["timeout"]) { net.idle? }
    end

    # always also wait for the document itself to finish loading
    poll(cfg["timeout"]) { page.evaluate("document.readyState") == "complete" }

    sleep cfg["wait"].to_f
  end

  # Current DOM as HTML, independent of Ferrum version
  def dom_html(page)
    html = page.evaluate("document.documentElement.outerHTML")
    return html if html.is_a?(String) && !html.empty?
    page.body
  end

  # Fully rendered DOM, after client-side JS has run
  def render(page, url, cfg)
    page.go_to(url)
    wait_until_ready(page, cfg)
    dom_html(page)
  end

  # Links become their plain text; images become their alt text (or vanish)
  def unwrap_links_and_images(main)
    main.css("img").each do |img|
      alt = img["alt"].to_s.strip
      if alt.empty?
        img.remove
      else
        img.replace(Nokogiri::XML::Text.new(alt, main.document))
      end
    end

    main.css("a").each { |a| a.replace(a.children) }
  end

  def to_markdown(main, cfg)
    main.css(cfg["remove"].join(", ")).remove
    main.xpath(".//comment()").remove

    unwrap_links_and_images(main)

    # keep the language on fenced code blocks
    main.css('div[class*="language-"]').each do |div|
      lang = div["class"][/language-([\w+-]+)/, 1]
      pre = div.at_css("pre")
      pre.parent["class"] = "highlight-#{lang}" if lang && pre
    end

    md = ReverseMarkdown.convert(
      main.inner_html,
      github_flavored: true,
      unknown_tags: :bypass   # default is pass_through, which keeps raw HTML
    )
    tidy(strip_html(md))
  end

  # Safety net: drop any leftover tags, but never touch code
  def strip_html(md)
    md.split(CODE_SPLIT_RE).each_with_index.map do |part, i|
      i.odd? ? part : part.gsub(%r{</?[a-zA-Z][^>]*>}, "")
    end.join
  end

  # Whitespace cleanup, never touching fenced code or inline code
  def tidy(md)
    cleaned = md.gsub(INVISIBLE_RE, "").split(CODE_SPLIT_RE).each_with_index.map do |part, i|
      next part if i.odd?

      part = part.gsub(/[\u00A0\u2007\u202F]/, " ")   # non-breaking spaces
      part = part.gsub(/[ \t]+\n/, "\n")              # trailing spaces
      part = part.gsub(/(?<=\S)[ \t]{2,}/, " ")       # runs of spaces inside a line
      part = part.sub(/\A[ \t]{2,}/, " ") unless i.zero?
      part
    end.join

    cleaned.gsub(/\n{3,}/, "\n\n").strip + "\n"
  end

  # Renders every eligible page and writes the .md files (plus the index)
  # into <project root>/<output_dir>. Returns true if it ran, false if disabled.
  def generate(site, cfg)
    unless enabled?(cfg)
      Jekyll.logger.info "Markdown export:", "disabled (set mcp_export: true or MCP_EXPORT=true)"
      return false
    end

    # heavy dependencies are loaded only when the export is on
    require "ferrum"
    require "webrick"

    index   = []
    skipped = 0
    failed  = 0
    base    = prod_base_url(site)
    out_dir = output_dir(cfg)
    src_abs = File.join(site.source, out_dir)
    server  = nil
    browser = nil

    begin
      items = (site.pages + site.documents).select { |i| candidate?(i) }
      total = items.size

      # start from a clean project-root folder so stale files don't linger
      FileUtils.rm_rf(src_abs)
      FileUtils.mkdir_p(src_abs)
      Jekyll.logger.info "Markdown export:", "#{total} candidate pages, writing to #{out_dir}/"

      server, port = start_server(site)
      browser = build_browser(cfg)
      page = browser.create_page
      local = "http://127.0.0.1:#{port}#{site.config['baseurl']}"

      items.each_with_index do |item, n|
        tag = "[#{n + 1}/#{total}]"

        # skip sources whose own front matter has no `permalink` key
        permalink = front_matter_permalink(site, item)
        if permalink.nil?
          skipped += 1
          Jekyll.logger.info "Markdown export:", "#{tag} #{item.url} - skipped (no permalink in front matter)"
          next
        end
        permalink = item.url if permalink.empty?   # empty value: fall back to the URL

        begin
          Jekyll.logger.info "Markdown export:", "#{tag} #{item.url} - rendering..."
          html = render(page, "#{local}#{item.url}", cfg)
          main = Nokogiri::HTML(html).at_css(cfg["selector"])
          unless main
            skipped += 1
            Jekyll.logger.warn "Markdown export:", "#{tag} #{item.url} - skipped (no <#{cfg['selector']}> found)"
            next
          end

          body = to_markdown(main, cfg)
          file = md_filename(permalink)
          rel  = "#{out_dir}/#{file}"

          File.write(File.join(src_abs, file), body)
          Jekyll.logger.info "Markdown export:", "#{tag} #{item.url} -> #{rel} (#{body.bytesize} bytes)"

          index << {
            "title"       => item.data["title"].to_s,
            "description" => item.data["description"].to_s,
            "url"         => "#{base}#{item.url.delete_prefix('/')}",
            "path"        => rel,
            "md_url"      => "#{base}#{rel}"
          }
        rescue => e
          failed += 1
          Jekyll.logger.warn "Markdown export:", "#{tag} #{item.url} - failed: #{e.class}: #{e.message}"
        end
      end

      # the index lives next to the md files, so it survives builds that skip generation
      File.write(File.join(src_abs, INDEX_FILE), JSON.pretty_generate(index))
      Jekyll.logger.info "Markdown export:", "done: #{index.size} written to #{out_dir}/, #{skipped} skipped, #{failed} failed"
    ensure
      browser&.quit
      server&.shutdown
    end

    true
  end

  # Copies <project root>/<output_dir> into _site, if that folder exists.
  # Independent of whether generation ran in this build.
  def copy_to_dest(site, cfg)
    out_dir  = output_dir(cfg)
    src_abs  = File.join(site.source, out_dir)
    return false unless Dir.exist?(src_abs)

    dest_abs = File.join(site.dest, out_dir)
    FileUtils.rm_rf(dest_abs)
    FileUtils.mkdir_p(File.dirname(dest_abs))
    FileUtils.cp_r(src_abs, dest_abs)

    # the index is also served from the site root
    index_src = File.join(src_abs, INDEX_FILE)
    FileUtils.cp(index_src, File.join(site.dest, INDEX_FILE)) if File.file?(index_src)

    Jekyll.logger.info "Markdown export:", "copied #{out_dir}/ to #{File.basename(site.dest)}/#{out_dir}/"
    true
  end
end

Jekyll::Hooks.register :site, :post_write do |site|

  Globals.putsColText(Globals::PURPLE,"Generating md content ...")

  cfg = McpExport.settings(site)

  modified_files = FileUtilities.read_json_file("#{site.data['buildConfig']["rawContentFolder"]}/modified_files.json")["files"]
  mf = modified_files ? modified_files.length : 0
  # mf = 1 # force md files generation

  if (mf == 0)
    Globals.moveUpOneLine
    Globals.clearLine
    Globals.putsColText(Globals::PURPLE,"Generating md content ... nothing to do! (no content changes)")
  else
    if McpExport.generate(site, cfg)
      Globals.putsColText(Globals::PURPLE,"Generating md content ... done")
    end
  end

  # always runs: copies doc-md from the project root into _site whenever it exists
  McpExport.copy_to_dest(site, cfg)
end