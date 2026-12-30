# computress

ASUS TUF GAMING X570-PLUS, BIOS 5031. Settings that matter:

- **Ai Tweaker → Ai Overclock Tuner**: D.O.C.P (RAM bandwidth is generation speed)
- **AURA (F4)**: Off; RAM and GPU LEDs have their own controllers, turned off by `rgb.nix`
- **Advanced → APM Configuration → ErP Ready**: Enable(S4+S5), lowers power while off; disables Wake-on-LAN
- **Qfan Control (F6)**: Silent for all fans

Keep **HD Audio Controller** and **SATA Port Enable** enabled: disabled in the BIOS they are left powered instead of
runtime-suspended by Linux, +2.5 W idle. C-state, Power Supply Idle Control and DF Cstates made no measurable
difference (Auto is fine).

## GPU power limit

`features.nixos.nvidia.powerLimit` (set in `power.nix`). Sweep from 2026-12-09: 16K-token prompt, 512 output tokens,
no reasoning, 3 runs each; GPU power sampled every 200 ms. Decode varies by about ±10% between identical runs (MTP
draft acceptance), so it is flat down to 130 W.

UD-Q4_K_XL (PolyStrata poly.12+8, auto window):

| Limit | Prefill tok/s | vs stock | Decode tok/s | vs stock | Prefill GPU W (avg / max) | Decode GPU W (avg / max) |
|---|---|---|---|---|---|---|
| 290 W (stock) | 1861 | 100% | 59.2 | 100% | 230 / 265 | 180 / 257 |
| 250 W | 1837 | 99% | 59.5 | 100% | 210 / 240 | 178 / 228 |
| 220 W | 1801 | 97% | 69.2 | 117% | 196 / 219 | 187 / 212 |
| 190 W | 1738 | 93% | 59.7 | 101% | 174 / 191 | 174 / 186 |
| 160 W | 1628 | 87% | 62.9 | 106% | 150 / 160 | 156 / 160 |
| 145 W | 1458 | 78% | 60.1 | 102% | 136 / 152 | 143 / 145 |
| 130 W | 1191 | 64% | 57.3 | 97% | 126 / 132 | 129 / 130 |
| 115 W | 894 | 48% | 49.5 | 84% | 113 / 115 | 114 / 115 |
| 100 W (card minimum) | 588 | 32% | 33.1 | 56% | 99 / 100 | 100 / 100 |

GSQ IQ3_XXS (2026-12-10, PolyStrata 3649b66f, `--window 2`, fresh boot with the model loaded at start). Decode is
GPU-bound here (230 W at stock vs 180 W for Q4), so it drops with the limit below 190 W:

| Limit | Prefill tok/s | vs stock | Decode tok/s | vs stock | Prefill GPU W (avg / max) | Decode GPU W (avg / max) |
|---|---|---|---|---|---|---|
| 290 W (stock) | 2489 | 100% | 131.6 | 100% | 222 / 274 | 233 / 261 |
| 250 W | 2428 | 98% | 132.8 | 101% | 212 / 247 | 230 / 242 |
| 220 W | 2384 | 96% | 131.1 | 100% | 194 / 220 | 213 / 220 |
| 200 W | 2358 | 95% | 129.8 | 99% | 179 / 201 | 196 / 200 |
| 190 W | 2315 | 93% | 128.3 | 97% | 171 / 191 | 186 / 190 |
| 160 W | 2178 | 88% | 123.2 | 94% | 147 / 160 | 158 / 160 |
| 145 W | 1979 | 80% | 113.4 | 86% | 136 / 145 | 144 / 145 |
| 130 W | 1621 | 65% | 95.7 | 73% | 125 / 131 | 129 / 130 |
| 115 W | 1221 | 49% | 72.2 | 55% | 112 / 117 | 115 / 115 |
| 100 W (card minimum) | 799 | 32% | 45.0 | 34% | 99 / 101 | 100 / 100 |

Set to 200 W (2026-12-10): Q4 prefill about 5% below stock, decode unchanged; IQ3_XXS -5% prefill, -1% decode, about
15% less energy per token. 160 W: -13% prefill on both; per prefill token about 25% less energy than stock on both,
per generated token 15% less on Q4 and 28% less on IQ3_XXS (for -6% decode). Below 145 W IQ3_XXS uses more energy
per token again.

## gpu-unlock (tested 2026-12-10, left off)

`features.nixos.nvidia.tensorUnlock` loads [gpu-unlock](https://github.com/Zagitta/gpu-unlock) from the initrd. On
this card it works: cuBLAS 8192³ FP16 GEMM with FP32 accumulate goes from 46 to 86 TFLOPS (FP16 accumulate: 82,
uncapped either way), at 200 W. PolyStrata barely uses that path: same benchmark as above, both models, baseline vs
unlocked on fresh boots:

| Prompt | Q4 prefill | IQ3_XXS prefill | Decode |
|---|---|---|---|
| 4K | +0.6% | +0.6% | unchanged (±5% noise) |
| 16K | +1.4% | +1.5% | unchanged |
| 64K | +1.5% | +1.9% | unchanged |
| 256K | +2.1% | +1.6% | unchanged |

Not power-bound: IQ3_XXS 64K prefill at 290 W 2697 -> 2736 tok/s unlocked (+1.4%), at 350 W 2644 -> 2679 (+1.3%);
prefill draws ~252 W either way, below both limits.

GPU idle and P8 unchanged. Not worth an out-of-tree module that reprograms the GPU before the driver, a tainted
kernel and a 100 MB initrd (28 MB without it) on the 511 MB ESP. Outputs are not byte-identical between boots with or
without it (PolyStrata itself isn't deterministic across restarts).

## Models (2026-12-11)

Swapped to fine-tunes: sergiogmn's Cyber in GSQ-RCO IQ3_XXS (default until 2026-12-14, then Q4_K_M; setup installs it as
family `qwen4`, its own size IQ3_XXS, with its embedded MTP layer; its n-gram shard is the GSQ table byte for byte) and
DealignAI's uncensored Q4_K_M (MTP head from its `mtp-*-Q4_K_M.gguf` sidecar), replacing GSQ IQ3_XXS, UD-Q4_K_XL and
SC117's abliterated UD-Q4_K_XL. Same benchmark as above at 200 W, `--window 2`, 2 runs each:

| Model | 4K prefill | 4K decode | 64K prefill | 64K decode |
|---|---|---|---|---|
| Cyber GSQ IQ3_XXS | 1766-1788 | 119-130 | 2452-2488 | 112-116 |
| DealignAI Q4_K_M | 1488-1511 | 76-86 | 2330-2434 | 73-96 |

Cyber runs like the GSQ build it is made from; Q4_K_M decodes faster than UD-Q4_K_XL did (~59 tok/s at 64K).

## 64 GB RAM (2026-12-12)

Second G.Skill F4-3200C16-32GTZN: DIMM_A2 + DIMM_B2 (dual channel), both 3200 MT/s (D.O.C.P). `rgb.nix` found the new
stick's ENE controller at 0x71 in rainbow mode and saved OFF to its flash on the first boot; off after the next reboot.

Flags: `--ple-direct` dropped, `--lock-experts` added (Cyber: 7318 experts outside VRAM, 8.3 GiB locked). Same
benchmark, 3 runs each (32 GB: the 2 runs of 2026-12-11), prefill / decode tok/s:

| Model, prompt | 32 GB, `--ple-direct` | 64 GB, `--ple-direct` | 64 GB, `--lock-experts` |
|---|---|---|---|
| Cyber 4K | 1766-1788 / 119-130 | 1893-1927 / 133-141 | 1894-1919 / 134-140 |
| Cyber 64K | 2452-2488 / 112-116 | 2510-2534 / 126-129 | 2502-2523 / 127-135 |
| Q4_K_M 4K | 1488-1511 / 76-86 | 1634-1656 / 103-116 | 1594-1643 / 102-115 |
| Q4_K_M 64K | 2330-2434 / 73-96 | 2472-2509 / 96-107 | 2459-2505 / 95-100 |

The gain is the second channel (experts outside VRAM are computed by the CPU from RAM): decode +10-15% on Cyber,
+15-35% on Q4_K_M, prefill +2-9%. The flags change no speed here: the `--ple-direct` reader served 99% of the table's
rows from its row cache. They keep the experts from being evicted under memory pressure and the table in the page
cache.

## Context 64K -> 128K (2026-12-14)

`features.nixos.polystrata.context = 131072`. 64 GB, `--lock-experts`, 200 W, 3 runs each, prefill / decode tok/s:

| Model | 64K limit, 64K prompt | 128K limit, 64K prompt | 128K limit, 125K prompt |
|---|---|---|---|
| Q4_K_M | 2145-2484 / 88-103 | 2464-2502 / 95-102 | 2525-2557 / 86-98 |
| Cyber IQ3_XXS | 2385-2493 / 118-126 | 2387-2485 / 121-129 | 2568-2587 / 118-120 |

The limit itself costs nothing: VRAM stays ~7.7 GB (the pool fills the card either way), RAM +0.6-0.9 GB. A 125K
prompt reads in ~49 s (64K: ~25 s); decode after it is 5-10% slower.

## Context 128K -> 256K (2026-12-29)

`features.nixos.polystrata.context = 262144`, not benchmarked on the current models yet. UD-Q4_K_XL on 2026-12-10 (32 GB,
200 W, 256K limit): a 64K prompt ran as fast as with the 64K limit, a 256K prompt read in ~103 s (2488 tok/s) and decoded
at 40 tok/s (59 at 64K).

## Old thinking trimmed at high and xhigh (2026-12-30)

`features.nixos.polystrata.trimThinkingAt`. Hermes sends all earlier thinking back with every request. In one agent run at
`high` that grew to 303K characters against 28K of tool results and text, and the model redid finished work for 10 of 14
minutes. One stuck turn replayed, one run each:

| Replay | Output tokens | "wait", "actually", "hmm" |
|---|---|---|
| as it was (thinking cap 4096) | 4220, capped | 55 |
| cap 24K | 11515 | 211 |
| `low` | 4216, capped | 63 |
| old thinking replaced by "Done with this step." | 104 | 0 |

The last one is a hint to the model as well. At first the option dropped all old thinking. The first two long Hermes
jobs at `high` (76 and about 45 turns) didn't loop, but the second one ended without its report: the 4096-token thinking
cap cut a useful app-by-app review off, and the model closed with one sentence and no tool call. Hence
`reasoning_budget_tokens = 16384`; a turn that does get stuck then takes up to ~3 min.

The fifth job looped the other way: past turns all showed empty thinking, the model copied that, and ran ~100 near-identical
tests without a thought. Placeholder text got copied as well. So the last paragraphs of each thought stay (600 characters).
14 turns of that chat replayed with the recorded tool calls, the model's own thinking sent back, at `low`, 2 runs each:

| Old thinking | Turns without thinking | "wait", "actually", "hmm" | Most tokens read again when a cut moved |
|---|---|---|---|
| none | 25 of 28 | 19 | - |
| end of each, 600 characters | 0 of 28 | 214 | - |
| last 4-7 thoughts whole | 0 of 28 | 350 | 35K |
| all | 0 of 28 | 238 | - |

## Chandra OCR 2 (2026-12-26)

PolyStrata only runs MoE models, so llama.cpp serves this dense 5.3B (Q6_K); llama-swap on port 8080 runs one engine at
a time. VRAM 5.7 GB with an 18432-token context. An A4 page takes ~18 s (1350-1600 prefill, 110 decode tok/s).

| Swap | Time to the answer |
|---|---|
| Chandra → Q4_K_M | 5 s |
| Q4_K_M → Cyber (first load) | 23 s |
| Cyber → Q4_K_M | 9 s |

Chandra only writes HTML; `chandra-markdown.py` (`llamaCpp.models.<name>.markdown`) runs llama-server and turns its
answers into Markdown. It stops a page that repeats itself and retries it up to twice. Streaming clients get the page
in one chunk.

The web UI is llama-swap's (`/ui/`, any user, API key as the password), PolyStrata's pages are under
`/upstream/<model>/`, e.g. `/upstream/qwen4-35b-a3b-q4_k_m/api-monitor`.
