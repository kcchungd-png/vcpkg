#!/usr/bin/env bash
set -Eeuo pipefail

# Compress files at or above 100,000,000 bytes into individual .7z archives.
# The original is removed only after the archive passes `7z t` and is below
# the size limit. This script does not perform any Git operations.
LIMIT=100000000

if (($# < 1)); then
  echo '用法：bash compress-and-commit.sh <檔案或資料夾> [...]' >&2
  exit 2
fi

paths=("$@")

if ! command -v 7z >/dev/null 2>&1; then
  echo '錯誤：找不到 7z。請先安裝 7-Zip，並確認 7z.exe 已加入 PATH。' >&2
  exit 1
fi

for path in "${paths[@]}"; do
  if [[ ! -e "$path" && ! -L "$path" ]]; then
    echo "錯誤：找不到路徑：$path" >&2
    exit 1
  fi
done

# Read null-delimited paths so spaces and most special characters are safe.
mapfile -d '' -t files < <(
  find "${paths[@]}" -type f ! -path '*/.git/*' -print0
)

temps=()
sources=()
archives=()

cleanup() {
  for tmp in "${temps[@]}"; do
    [[ -e "$tmp" ]] && rm -f -- "$tmp"
  done
}
trap cleanup EXIT

# Compress and validate every candidate before deleting any source file.
for file in "${files[@]}"; do
  size=$(wc -c < "$file")
  size=${size//[[:space:]]/}

  if (( size >= LIMIT )); then
    archive="${file}.7z"
    tmp="${archive}.tmp.$$"

    if [[ -e "$archive" || -e "$tmp" ]]; then
      echo "錯誤：壓縮檔或暫存檔已存在：$archive" >&2
      exit 1
    fi

    echo "壓縮：$file"
    sources+=("$file")
    archives+=("$archive")
    temps+=("$tmp")

    7z a -t7z -mx=9 "$tmp" "$file" >/dev/null

    if ! 7z t "$tmp" >/dev/null; then
      echo "錯誤：7z 完整性檢查失敗：$file" >&2
      exit 1
    fi

    compressed_size=$(wc -c < "$tmp")
    compressed_size=${compressed_size//[[:space:]]/}

    if (( compressed_size >= LIMIT )); then
      echo "錯誤：壓縮後仍達 100 MB，保留原檔並停止：$file" >&2
      exit 1
    fi
  fi
done

# Publish all verified archives, then remove their originals.
for i in "${!sources[@]}"; do
  if [[ -e "${archives[$i]}" ]]; then
    echo "錯誤：壓縮檔在處理期間出現，保留原檔：${archives[$i]}" >&2
    exit 1
  fi
  mv -- "${temps[$i]}" "${archives[$i]}"
done

for source in "${sources[@]}"; do
  rm -- "$source"
done

if ((${#sources[@]} == 0)); then
  echo '沒有找到達到 100 MB 的檔案。'
else
  echo "完成：已壓縮並移除 ${#sources[@]} 個原始檔案。"
fi
