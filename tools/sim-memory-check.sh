#!/bin/bash
# Checks that the Mac has enough free memory for Xcode + one iOS simulator.
# Local LLM servers (Ollama, MLX/Python) share this machine; this never stops them.
set -eu
MIN_GB="${LOCKBOX_SIM_MIN_FREE_GB:-16}"
total_bytes=$(sysctl -n hw.memsize)
free_pct=$(memory_pressure | awk -F': ' '/free percentage/ {gsub("%","",$2); print $2}')
free_gb=$(( total_bytes / 1073741824 * free_pct / 100 ))
echo "Free memory: ~${free_gb} GB (${free_pct}% of $(( total_bytes / 1073741824 )) GB); need ${MIN_GB} GB."
echo "Largest processes:"
ps -axo rss,comm | sort -rn | head -5 | awk '{n=split($2,a,"/"); printf "  %5.1f GB  %s\n", $1/1048576, a[n]}'
llm=$(ps -axo comm | grep -iE 'ollama|llama|lmstudio|mlx|vllm' | awk -F/ '{print $NF}' | sort -u | tr '\n' ' ' || true)
[ -n "$llm" ] && echo "Local LLM processes: $llm"
if [ "$free_gb" -lt "$MIN_GB" ]; then
  echo "Not enough free memory for the simulator. Ask the owner before freeing any." >&2
  exit 1
fi
echo "OK to run the simulator."
