#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$REPO_ROOT/.." && pwd)"
WHEELS="$ROOT/data/training-wheels"
cd "$REPO_ROOT"

export PIP_INDEX_URL="${PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}"
export UV_HTTP_TIMEOUT=600
export UV_CONCURRENT_DOWNLOADS=12
export MAX_JOBS="${MAX_JOBS:-8}"
export TORCH_CUDA_ARCH_LIST=8.6
export FLASH_ATTN_CUDA_ARCHS=80
export FLASH_ATTENTION_FORCE_BUILD=TRUE
export NVTE_CUDA_ARCHS=86
# The runtime image provides CUDA math-library headers via NVIDIA Python wheels.
NVIDIA_DIR="$(python3 -c 'import nvidia, pathlib; print(pathlib.Path(nvidia.__file__).parent)')"
export CPATH="$(find "$NVIDIA_DIR" -mindepth 2 -maxdepth 2 -type d -name include ! -path '*/cu13/*' | paste -sd:):${CPATH:-}"
export LIBRARY_PATH="$(find "$NVIDIA_DIR" -mindepth 2 -maxdepth 2 -type d -name lib ! -path '*/cu13/*' | paste -sd:):${LIBRARY_PATH:-}"

# Keep the CUDA12.9 versions embedded in the official vLLM image.
python3 -m pip list --format=freeze | grep -Ei '^(torch(==|vision==|audio==)|vllm==|triton==|flashinfer-|cuda-|nvidia-)' > /tmp/officebench-gpu-constraints.txt
uv pip install --python "$(command -v python3)" --index-url "$PIP_INDEX_URL" \
    --constraint /tmp/officebench-gpu-constraints.txt \
    -e . -e ./verl \
    "ray[default]==2.54.1" TransferQueue==0.1.11 transformers==5.12.1 \
    cachetools loguru pyzmq fastapi uvicorn einops nvtx pytest-asyncio docker \
    "liger-kernel>=0.8.2" qwen-vl-utils math-verify latex2sympy2_extended \
    onnx onnxscript nvdlfw-inspect ninja cmake packaging \
    "$WHEELS"/megatron_core-0.19.2-*.whl flash-linear-attention==0.5.2 \
    megatron-energon==7.4.1 nvidia-modelopt==0.44.0 \
    "wandb==0.29.0" "trackio==0.47.1"

# verl's lock intentionally ignores Megatron-Bridge's conflicting optional pins.
python3 -m pip install --no-deps "$WHEELS"/megatron_bridge-0.6.2-py3-none-any.whl
while compgen -G "$WHEELS/*.aria2" >/dev/null; do sleep 10; done
python3 -m pip install --no-deps "$WHEELS"/transformer_engine-2.12.0-*.whl "$WHEELS"/transformer_engine_cu12-2.12.0-*.whl
python3 -m pip install --no-build-isolation --no-deps "$WHEELS"/transformer_engine_torch-2.12.0.tar.gz
MAX_JOBS="${FLASH_ATTN_BUILD_JOBS:-32}" python3 -m pip install --no-build-isolation --no-deps "$WHEELS"/flash_attn-2.8.3.post2.tar.gz
# FlashAttention post2 is the maintenance release of 2.8.3 with the same API.
python3 - <<'PY'
from importlib.util import find_spec
from pathlib import Path
p = Path(find_spec("transformer_engine").origin).parent / "pytorch/attention/dot_product_attention/utils.py"
s = p.read_text().replace('max_version = PkgVersion("2.8.3")', 'max_version = PkgVersion("2.8.3.post2")')
# RTX 3090 supports head_dim=256 with dropout=0 on FlashAttention 2.8.3.post2.
# Verified with BF16 GQA and an actual CP2 THD forward/backward.
old = 'and device_compute_capability not in ((8, 0), (9, 0), (10, 0), (12, 0))'
new = old + '\n            and not (device_compute_capability == (8, 6) and attention_dropout == 0.0)'
if new not in s:
    s = s.replace(old, new)
p.write_text(s)
PY
python3 -m pip install --no-deps "$ROOT"/data/agent-dx/install/current/sdk/adx_environment-*.whl

python3 -c 'import torch, vllm, megatron.core, transformer_engine.pytorch, flash_attn; from megatron.bridge import AutoBridge; import uni_agent; assert torch.cuda.device_count() == 8; print(torch.__version__, torch.version.cuda, vllm.__version__, "CUDA devices", torch.cuda.device_count())'
