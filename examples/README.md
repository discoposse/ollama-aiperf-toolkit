# Benchmark Examples

This folder contains ready-to-use command examples for running AIPerf against a local Ollama instance.

## Files

- `benchmark-examples.sh` — A collection of common benchmark commands with comments. You can source or copy commands from it.

## Quick Usage

```bash
# Activate your AIPerf environment
source ~/venv/bin/activate

# View the examples
cat benchmark-examples.sh

# Or run it to print suggested commands
./benchmark-examples.sh
```

Feel free to extend this folder with more realistic workloads, trace replay examples, or parameter sweeps.

This now includes:

- **Section 6** — Mooncake/Tracerator trace replay (sibling [tracerator](https://github.com/ewright/tracerator) repo or any Mooncake-format JSONL). Use the small demo trace for fast local validation of bursts and hash_id-driven KV prefix behavior via `--custom-dataset-type mooncake_trace --fixed-schedule`.
- **Section 7** — SemiAnalysis Weka agentic trace replay ([cc-traces-weka-with-subagents-060826-256k](https://huggingface.co/datasets/semianalysisai/cc-traces-weka-with-subagents-060826-256k)). Documents common pitfalls: PyPI `aiperf` lacks the `semianalysis_cc_traces_weka_*` loaders (use the [SemiAnalysis fork](https://github.com/SemiAnalysisAI/aiperf) `cjq/agentx-v0.3` branch); the HF card's `semianalysis_cc_traces_weka_with_subagents_256k` alias targets the older 052726-256k corpus (use `semianalysis_cc_traces_weka_with_subagents_060826_256k` for June 2026); full-corpus configure needs `AIPERF_DATASET_CONFIGURATION_TIMEOUT=1800`; and `--max-context-length` must match vLLM's `max_model_len` (default Qwen2.5-7B is 32768 — using 256000 causes `VLLMValidationError` on long trace turns).
