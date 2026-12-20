import re
import sys
import json
import os
import string
import psutil
import logging
import warnings
import traceback
import multiprocessing
from concurrent.futures import ProcessPoolExecutor, as_completed
from concurrent.futures.process import BrokenProcessPool

# Must be set before transformers is imported
os.environ['TF_CPP_MIN_LOG_LEVEL'] = '3'
os.environ["XLA_FLAGS"] = "--xla_cpu_enable_fast_math=false"
os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")

from transformers import AutoModelForSeq2SeqLM, AutoTokenizer

# === THREAD SAFETY WARNING ===
import langdetect
from langdetect import detect, LangDetectException

# === SUPPRESS WARNINGS/LOGS ===
warnings.filterwarnings("ignore", message="resource_tracker: There appear to be")
warnings.filterwarnings("ignore", category=FutureWarning, module="huggingface_hub.file_download")
logging.getLogger('absl').setLevel(logging.ERROR)
logging.getLogger('tensorflow').setLevel(logging.FATAL)
from transformers.utils import logging as hf_logging
hf_logging.set_verbosity_error()

# === CUSTOM MODULE IMPORT ===
tools_py_path = os.path.abspath(os.path.join('tools_py'))
if tools_py_path not in sys.path:
    sys.path.append(tools_py_path)
from modules.globals import get_key_value_from_yml, clean_up_text, get_the_modified_files

# The model is public, so send no token. False (not None) also ignores tokens saved on this machine.
# For a private or gated model, put a valid token here instead.
auth_token = False


# === FIXED SEED FOR LANGDETECT ===
langdetect.detector_factory.DetectorFactory.seed = 42

# === SETTINGS ===
build_settings_path = '_data/buildConfig.yml'
rawContentFolder = get_key_value_from_yml(build_settings_path, 'rawContentFolder')
summary_cfg = get_key_value_from_yml(build_settings_path, 'pyPageSummary')
if not isinstance(summary_cfg, dict):
    summary_cfg = {}
summaryLength = summary_cfg['summaryLength']
usePrompt = summary_cfg['usePrompt']
return_tensors = summary_cfg['tokenizer']['return_tensors']
prompt = summary_cfg['tokenizer']['prompt']
max_length = summary_cfg['tokenizer']['max_length']
truncation = summary_cfg['tokenizer']['truncation']
skip_special_tokens = summary_cfg['tokenizer']['skip_special_tokens']
model_name = summary_cfg['model']['name']
model_max_length = summary_cfg['model']['max_length']
model_min_length = summary_cfg['model']['min_length']
model_length_penalty = summary_cfg['model']['length_penalty']
model_num_beams = summary_cfg['model']['num_beams']
model_early_stopping = summary_cfg['model']['early_stopping']

# Rough RAM needed by ONE worker. Raise it for large models.
MEM_PER_WORKER_GB = float(os.environ.get("SUMMARY_MEM_PER_WORKER_GB", "4"))

# === GLOBALS (PER PROCESS) ===
model = None
tokenizer = None


def log(message):
    """Progress goes to stderr, so stdout stays pure JSON."""
    #print(f"[pid {os.getpid()}] {message}", file=sys.stderr, flush=True)


def load_model():
    loaded_model = AutoModelForSeq2SeqLM.from_pretrained(model_name, token=auth_token)
    loaded_tokenizer = AutoTokenizer.from_pretrained(model_name, token=auth_token, use_fast=False)
    return loaded_model, loaded_tokenizer


# === INITIALIZER ===
def init_worker(num_threads):
    global model, tokenizer
    import torch
    torch.set_num_threads(num_threads)  # stop workers fighting over the same cores
    #log("loading model...")
    model, tokenizer = load_model()
    #log("model ready")


# === HELPERS ===
def strip_if_only_punctuation(text: str) -> str:
    if text and all(char in string.punctuation for char in text.strip()):
        return ''
    return text


import nltk
from nltk.tokenize import sent_tokenize


def ensure_nltk_data():
    """Run once in the parent, not in every worker."""
    for package in ('punkt', 'punkt_tab'):  # newer NLTK needs punkt_tab
        try:
            nltk.data.find(f'tokenizers/{package}')
        except LookupError:
            #log(f"downloading nltk {package}...")
            nltk.download(package, quiet=True)


def is_sentence_complete(sentence: str) -> bool:
    """
    Checks if a sentence appears complete using simple heuristics:
    - Ends with punctuation
    - Has subject-like word (e.g. pronoun or noun)
    - Is not too short or just a prepositional phrase
    """
    if not sentence:
        return False
    if len(sentence.split()) < 4:
        return False
    if not re.search(r'\b(I|you|we|they|he|she|it|this|that|these|those|[A-Z][a-z]+)\b', sentence):
        return False
    if not sentence[-1] in '.!?':
        return False
    return True


def format_sentences(text: str) -> str:
    """
    Cleans and formats text into complete, logical sentences.
    - Strips and normalizes whitespace
    - Capitalizes the first word
    - Ensures proper sentence punctuation
    - Skips or attempts to fix incomplete fragments
    """
    if not text or not isinstance(text, str):
        return ""

    # Normalize whitespace
    text = re.sub(r'\s+', ' ', text).strip()

    # Tokenize into sentences
    sentences = sent_tokenize(text)

    formatted = []
    for raw_sentence in sentences:
        sentence = raw_sentence.strip()

        # Capitalize first word
        if sentence and not sentence[0].isupper():
            sentence = sentence[0].upper() + sentence[1:]

        # Add period if missing
        if sentence and sentence[-1] not in '.!?':
            sentence += '.'

        # Only keep if it seems logically complete
        if is_sentence_complete(sentence):
            formatted.append(sentence)

    return ' '.join(formatted)


import langcodes


def get_language_name(lang_code):
    try:
        return langcodes.Language.get(lang_code).language_name().capitalize()
    except Exception:
        return "English"


def detect_language_langdetect(text, permalink):
    text = text.strip()
    if len(text) < 10:
        print(f"\033[31m- PERMALINK: {permalink} ... Text too short, fallback to 'en'\033[0m", file=sys.stderr)
        return "en"
    try:
        return detect(text)
    except LangDetectException:
        print(f"\033[31m- PERMALINK: {permalink} ... LangDetectException, fallback to 'en'\033[0m", file=sys.stderr)
        return "en"


def clean_model_output(text):
    text = re.sub(r'<extra_id_\d+>', '', text)
    text = re.sub(r'<\/?pad>', '', text)
    return text.strip()


def preprocess_text(text):
    text = re.sub(r'```.*?```', '', text, flags=re.DOTALL)
    text = re.sub(r'^(?: {4}|\t).*(\n|$)', '', text, flags=re.MULTILINE)
    text = re.sub(r'[^\w\s.,!?;:\-–—"\'()\[\]{}]', '', text)
    return text.strip()


def summarize_text(text, lang="en"):
    if tokenizer is None or model is None:
        raise RuntimeError("Tokenizer or model not initialized in subprocess")

    text = preprocess_text(text)

    full_prompt = prompt % (get_language_name(lang), summaryLength)
    modelPrompt = f'{full_prompt}: ' + text if usePrompt else text

    inputs = tokenizer.encode(
        modelPrompt,
        return_tensors=return_tensors,
        max_length=max_length,
        truncation=truncation
    )

    outputs = model.generate(
        inputs,
        max_length=model_max_length,
        min_length=model_min_length,
        length_penalty=model_length_penalty,
        num_beams=model_num_beams,
        early_stopping=model_early_stopping
    )

    interpretation = tokenizer.decode(outputs[0], skip_special_tokens=skip_special_tokens)
    interpretation = clean_model_output(interpretation)
    words = interpretation.split()
    if len(words) > summaryLength:
        interpretation = ' '.join(words[:summaryLength])
    interpretation = clean_up_text(interpretation, [f'{prompt}:', f'{full_prompt}:'])
    return interpretation


def write_summary(payload):
    # Only the parent process calls this, so no lock is needed
    summaries_path = f'{rawContentFolder}/autoSummary.json'
    summaries_data = {"summaries": []}
    if os.path.exists(summaries_path):
        with open(summaries_path, 'r', encoding='utf-8') as file:
            summaries_data = json.load(file)

    for entry in summaries_data["summaries"]:
        if entry["permalink"] == payload["permalink"]:
            entry["summary"] = payload["summary"]
            break
    else:
        summaries_data["summaries"].append(payload)

    # Write to a temp file first, so killing the script can't corrupt the JSON
    temp_path = f'{summaries_path}.tmp'
    with open(temp_path, 'w', encoding='utf-8') as file:
        json.dump(summaries_data, file, indent=4)
    os.replace(temp_path, summaries_path)


def process_file_mp(file_name):
    try:
        with open(file_name, 'r', encoding='utf-8') as file:
            text = file.read()
    except Exception as error:
        log(f"failed to read {file_name}: {error}")
        return {"message": f"failed to read {file_name}", "payload": {}}

    permalink = os.path.basename(file_name)[:-4].replace('_', '/')
    try:
        lang = detect_language_langdetect(text, permalink)
    except Exception:
        lang = 'en'

    #log(f"summarizing {permalink}...")
    summary = summarize_text(text, lang=lang)

    full_prompt = prompt % (get_language_name(lang), summaryLength)
    summary = format_sentences(summary)
    summary = summary.replace(full_prompt, '').strip()
    summary = strip_if_only_punctuation(summary).strip()

    print(f"\033[33m- PERMALINK: {permalink} ... {lang}\033[0m", file=sys.stderr, flush=True)

    return {
        "message": f"processed {permalink}",
        "payload": {
            "permalink": permalink,
            "summary": summary
        }
    }


def pick_worker_count(file_count):
    """Limit workers by CPU AND free RAM: every worker holds its own model."""
    by_cpu = max(1, (os.cpu_count() or 1) // 4)
    by_memory = max(1, int(psutil.virtual_memory().available / (MEM_PER_WORKER_GB * 1024 ** 3)))
    override = os.environ.get("SUMMARY_WORKERS")
    limit = int(override) if override else min(by_cpu, by_memory)
    return max(1, min(file_count, limit))


def process_files(file_names):
    ensure_nltk_data()

    # Load once here first: downloads the model a single time, and a bad token,
    # model name or missing package fails loudly before any worker starts.
    #log(f"checking that {model_name} loads...")
    load_model()

    workers = pick_worker_count(len(file_names))
    threads = max(1, (os.cpu_count() or 1) // workers)
    #log(f"{len(file_names)} file(s), {workers} worker(s), {threads} thread(s) each")

    failed = []
    try:
        with ProcessPoolExecutor(
            max_workers=workers,
            mp_context=multiprocessing.get_context('spawn'),
            initializer=init_worker,
            initargs=(threads,)
        ) as pool:
            futures = {pool.submit(process_file_mp, name): name for name in file_names}

            # Save each result as it arrives, not all at the end
            for done, future in enumerate(as_completed(futures), start=1):
                file_name = futures[future]
                try:
                    result = future.result()
                except BrokenProcessPool:
                    raise
                except Exception:
                    log(f"FAILED {file_name}\n{traceback.format_exc()}")
                    failed.append(file_name)
                    continue

                if result.get("payload"):
                    write_summary(result["payload"])
                    print(json.dumps(result), flush=True)
                log(f"progress {done}/{len(file_names)}")
    except BrokenProcessPool:
        sys.exit("A worker process died (often out of memory). "
                 "Retry with SUMMARY_WORKERS=1 and check the messages above.")

    if failed:
        sys.exit(f"{len(failed)} file(s) failed: {', '.join(failed)}")


# === ENTRY POINT ===
if __name__ == "__main__":
    modified_files = get_the_modified_files()
    if modified_files:
        process_files(modified_files)
