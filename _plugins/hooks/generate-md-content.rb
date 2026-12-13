require "nokogiri"
require "reverse_markdown"
require "json"
require "yaml"
require "fileutils"

Jekyll::Hooks.register :site, :post_write do |site|
  index = []
  base = "#{site.config['url']}#{site.config['baseurl']}"

  (site.pages + site.documents).each do |item|
    # skip static files and anything that isn't rendered HTML
    next unless item.respond_to?(:output) && item.output && item.output_ext == ".html"
    next if item.data["mcp"] == false

    # change "main" if your content uses another wrapper
    main = Nokogiri::HTML(item.output).at_css("main")
    unless main
      # Jekyll.logger.warn "Markdown export:", "no <main> in #{item.url}, skipped"
      next
    end

    main.css("nav, script, style, .no-mcp").remove

    # keep the language on fenced code blocks
    main.css('div[class*="language-"]').each do |div|
      lang = div["class"][/language-([\w+-]+)/, 1]
      pre = div.at_css("pre")
      pre.parent["class"] = "highlight-#{lang}" if lang && pre
    end

    path = item.url.sub(/\.html$/, "").sub(%r{/$}, "/index") + ".md"

    meta = {
      "title" => item.data["title"].to_s,
      "description" => item.data["description"].to_s,
      "url" => "#{base}#{item.url}"
    }

    body = ReverseMarkdown.convert(main.inner_html, github_flavored: true)

    target = File.join(site.dest, path)
    FileUtils.mkdir_p(File.dirname(target))
    File.write(target, "#{meta.to_yaml}---\n\n#{body}")

    index << meta.merge("path" => path, "md_url" => "#{base}#{path}")
  end

  File.write(File.join(site.dest, "mcp-index.json"), JSON.pretty_generate(index))
  Jekyll.logger.info "Markdown export:", "#{index.size} files written"
end