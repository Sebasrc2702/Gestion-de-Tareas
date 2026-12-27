#!/usr/bin/env bash
set -euo pipefail

AUDIO_FILE="${1:-}"
if [[ -z "$AUDIO_FILE" || ! -f "$AUDIO_FILE" ]]; then
  echo "archivo de audio no valido" >&2
  exit 1
fi

WHISPER_BIN="${WHISPER_BIN:-$(command -v whisper || true)}"
if [[ -n "$WHISPER_BIN" && -x "$WHISPER_BIN" ]]; then
  OUT_DIR="$(mktemp -d)"
  trap 'rm -rf "$OUT_DIR"' EXIT
  "$WHISPER_BIN" "$AUDIO_FILE" \
    --language Spanish \
    --model base \
    --output_format txt \
    --output_dir "$OUT_DIR" >/dev/null 2>&1
  base_name="$(basename "${AUDIO_FILE%.*}")"
  cat "${OUT_DIR}/${base_name}.txt"
  exit 0
fi

echo "no hay motor de transcripcion instalado (whisper-cli o whisper)" >&2
exit 1
