#!/usr/bin/env bash
# detect_fake.sh — Run CNNDetection in an isolated Docker container
# Usage: ./detect_fake.sh <path-to-image>
#        ./detect_fake.sh /path/to/folder   (batch mode)

set -euo pipefail

IMAGE_NAME="cnn-detector"
DOCKERFILE_DIR="$(cd "$(dirname "$0")" && pwd)"

# ── Colours ────────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'
info() { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() {
  echo -e "${RED}[ERROR]${NC} $*" >&2
  exit 1
}

# ── Preflight checks ───────────────────────────────────────────────────────────
command -v docker &>/dev/null || error "Docker is not installed or not in PATH."
[ $# -eq 1 ] || error "Usage: $0 <image-file-or-folder>"

INPUT="$(realpath "$1")"
[ -e "$INPUT" ] || error "Path not found: $INPUT"

# ── Build image if not already built ──────────────────────────────────────────
if ! docker image inspect "$IMAGE_NAME" &>/dev/null; then
  info "Docker image '$IMAGE_NAME' not found — building now (first run only, may take a few minutes)..."

  # Write Dockerfile inline if it doesn't exist next to this script
  DOCKERFILE="$DOCKERFILE_DIR/Dockerfile"
  if [ ! -f "$DOCKERFILE" ]; then
    cat >"$DOCKERFILE" <<'EOF'
FROM python:3.10-slim

RUN useradd -m -u 1000 sandbox
WORKDIR /app

RUN apt-get update && apt-get install -y git wget --no-install-recommends && \
    pip install torch torchvision timm pillow --no-cache-dir && \
    git clone https://github.com/PeterWang512/CNNDetection . && \
    mkdir -p weights && \
    wget "https://www.dropbox.com/s/2g2jagq2jn1fd0i/blur_jpg_prob0.5.pth?dl=1" \
         -O weights/blur_jpg_prob0.5.pth && \
    apt-get remove -y git wget && apt-get autoremove -y && \
    rm -rf /var/lib/apt/lists/*

USER sandbox
ENTRYPOINT ["python", "demo.py"]
EOF
    info "Dockerfile written to $DOCKERFILE"
  fi

  docker build -t "$IMAGE_NAME" "$DOCKERFILE_DIR"
  info "Build complete."
else
  info "Docker image '$IMAGE_NAME' already exists — skipping build."
fi

# ── Determine mount & args ─────────────────────────────────────────────────────
if [ -d "$INPUT" ]; then
  # Batch mode: mount the folder, pass each image file
  MOUNT_SRC="$INPUT"
  MOUNT_DST="/images"
  warn "Batch mode: processing all .jpg/.jpeg/.png files in $INPUT"
  FILES=()
  while IFS= read -r -d '' f; do
    FILES+=("/images/$(basename "$f")")
  done < <(find "$INPUT" -maxdepth 1 \( -iname "*.jpg" -o -iname "*.jpeg" -o -iname "*.png" \) -print0)
  [ ${#FILES[@]} -gt 0 ] || error "No .jpg/.jpeg/.png files found in $INPUT"
  EXTRA_ARGS=("${FILES[@]}")
else
  # Single file mode
  MOUNT_SRC="$(dirname "$INPUT")"
  MOUNT_DST="/images"
  EXTRA_ARGS=("-f" "/images/$(basename "$INPUT")")
fi

# ── Run in isolated container ──────────────────────────────────────────────────
info "Running analysis with network disabled and read-only filesystem..."
echo ""

docker run \
  --rm \
  --network none \
  --read-only \
  --tmpfs /tmp \
  --cap-drop ALL \
  --memory 4g \
  --cpus 2 \
  -v "${MOUNT_SRC}:${MOUNT_DST}:ro" \
  "$IMAGE_NAME" \
  --use_cpu \
  "${EXTRA_ARGS[@]}"

echo ""
info "Done. Container has been removed."
