# Metal System Trace baseline summary (idle, 1.2.8 build 16)

Trace: `xctrace record --template "Metal System Trace" --attach 27897 --time-limit 6s` during a baseline idle run (no audio, static canvas, Balanced).
Trace window 7.04 s. Raw .trace (104 MB) is kept outside the repo at `/tmp/baseline-metal-idle.trace`.

Submission→completion latency for 392 matched command buffers (from metal-application-command-buffer-submissions and metal-command-buffer-completed):
- average 10.74 ms, P50 11.50 ms, P95 14.77 ms, P99 15.98 ms, max 21.31 ms
- app-reported MTLCommandBuffer.gpuEnd−gpuStart in baseline-idle: average 8.90 ms, max 20.12 ms

Metal GPU interval rows by pass label. These intervals have nesting/overlap and are NOT additive as exclusive pass times; use only for relative bottleneck ordering. Sum of these raw rows exceeds the trace window. `n`, mean, P50 and P95 are from the raw rows:

| pass interval label | n | mean ms | P50 ms | P95 ms | max ms |
|---|---:|---:|---:|---:|---:|
| FX.Bloom.V | 1805 | 3.274 | 1.096 | 8.511 | 16.821 |
| FX.Bloom.Downsample | 1772 | 3.281 | 1.083 | 8.451 | 16.766 |
| FX.Bloom.H | 1784 | 3.136 | 1.028 | 8.481 | 16.798 |
| FX.OverlayComposite | 751 | 2.202 | 2.482 | 5.555 | 14.610 |
| FX.FeatureExtract | 605 | 2.501 | 3.293 | 5.239 | 7.651 |
| FX.MotionMask | 583 | 1.357 | 0.751 | 6.294 | 8.960 |
| FX.MotionLuma | 604 | 0.847 | 0.266 | 5.548 | 9.598 |
| FX.LuminanceStats.V | 509 | 0.705 | 0.616 | 2.042 | 6.832 |
| FX.LuminanceStats.H | 487 | 0.678 | 0.517 | 1.835 | 6.567 |
| FX.LuminancePrefilter | 505 | 0.413 | 0.276 | 1.054 | 3.013 |
| FX.OverlayCompos | 2 | 2.351 | 2.351 | 0.061 | 4.641 |

Interpretation: the 9-pass bloom cascade (3 levels × downsample + H blur + V blur), the full-screen overlay composite and the full-resolution feature extract are the dominant GPU families in idle (even though all light activities are zero in that run). The trace was taken before the idle fast path. It motivated: (1) skip idle composite and source updates entirely, (2) detect static screens via motion readback and reuse cached features, (3) skip steady ambient composites. Per-pass exclusive timing would need a hardware counter capture; this xctrace export is used only for ranking.
