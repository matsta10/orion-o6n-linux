#!/usr/bin/env python3
# Real-workload test against llama-server: short chat, ~8k-token doc summary, ~15k-token doc question.
import json, time, urllib.request, glob

U = "http://localhost:8080"

def post(path, body, timeout=1800):
    req = urllib.request.Request(U + path, json.dumps(body).encode(), {"Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(req, timeout=timeout))

def tok(s):
    return len(post("/tokenize", {"content": s})["tokens"])

src = "".join(open(f, errors="ignore").read() + "\n\n"
              for f in sorted(glob.glob("/root/src/llama.cpp/docs/**/*.md", recursive=True)))

def doc(n):  # binary-search a prefix of src that is ~n tokens
    lo, hi = 0, len(src)
    while hi - lo > 2000:
        mid = (lo + hi) // 2
        lo, hi = (mid, hi) if tok(src[:mid]) < n else (lo, mid)
    return src[:lo]

cases = [
    ("short chat", "Explain in a few paragraphs how a bicycle derailleur works.", 300),
    ("8k doc summary", doc(8000) + "\n\nSummarise the documentation above in about 10 bullet points.", 300),
    ("15k doc question", doc(15000) + "\n\nBased on the documentation above, which backends does llama.cpp support? Answer briefly.", 200),
]

print(f"{'case':18} {'prompt tok':>10} {'TTFT s':>8} {'pp t/s':>7} {'gen tok':>7} {'tg t/s':>7} {'total s':>8}")
for name, prompt, n in cases:
    t = time.time()
    r = post("/v1/chat/completions", {
        "messages": [{"role": "user", "content": prompt}], "max_tokens": n, "temperature": 0,
        "cache_prompt": False, "ignore_eos": True, "chat_template_kwargs": {"enable_thinking": False}})
    tm = r["timings"]
    print(f"{name:18} {tm['prompt_n']:>10} {tm['prompt_ms']/1000:>8.1f} {tm['prompt_per_second']:>7.1f} "
          f"{tm['predicted_n']:>7} {tm['predicted_per_second']:>7.2f} {time.time()-t:>8.1f}", flush=True)
