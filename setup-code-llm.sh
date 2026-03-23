#!/bin/bash
#
# Self-Hosted Code LLM for OpenCode/Cursor/Continue
# ==================================================
# One-command setup for Vultr GPU instance
#
# Recommended: Vultr Cloud GPU - A100 40GB ($2.50/hr)
#              or A10 24GB ($1.00/hr) for smaller models
#
# Usage:
#   1. Create Vultr Cloud GPU instance (Ubuntu 22.04)
#   2. SSH in: ssh root@your-ip
#   3. Run: curl -sSL https://your-url/setup.sh | bash
#   4. Configure OpenCode to use http://your-ip:8000/v1
#
# Models supported:
#   - Qwen/Qwen2.5-Coder-32B-Instruct (best, needs 24GB+)
#   - deepseek-ai/deepseek-coder-33b-instruct (excellent)
#   - codellama/CodeLlama-34b-Instruct-hf (good)
#   - Qwen/Qwen2.5-Coder-7B-Instruct (fast, needs 8GB+)
#   - deepseek-ai/deepseek-coder-6.7b-instruct (fast)
#
set -e

# ═══════════════════════════════════════════════════════════════════════════════
# CONFIGURATION — Edit these
# ═══════════════════════════════════════════════════════════════════════════════

# Model to run (choose based on your GPU VRAM)
# For A100 40GB / A10 24GB:
MODEL="Qwen/Qwen2.5-Coder-32B-Instruct"
# For smaller GPUs (16GB):
# MODEL="Qwen/Qwen2.5-Coder-7B-Instruct"
# MODEL="deepseek-ai/deepseek-coder-6.7b-instruct"

# Server settings
HOST="0.0.0.0"
PORT="8000"

# Quantization (reduces VRAM, slight quality loss)
# Options: none, awq, gptq, squeezellm
QUANTIZATION="none"  # Use "awq" if running out of VRAM

# Max context length (longer = more VRAM)
MAX_MODEL_LEN="16384"  # 16K context, increase to 32768 if you have VRAM

# Tensor parallelism (for multi-GPU)
TENSOR_PARALLEL="1"  # Set to 2 for dual GPU

# API key (optional, for security)
API_KEY=""  # Set to require authentication

# HuggingFace token (needed for gated models)
HF_TOKEN=""  # Get from https://huggingface.co/settings/tokens

# ═══════════════════════════════════════════════════════════════════════════════
# COLORS
# ═══════════════════════════════════════════════════════════════════════════════

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log() { echo -e "${GREEN}[$(date '+%H:%M:%S')]${NC} $1"; }
warn() { echo -e "${YELLOW}[$(date '+%H:%M:%S')] WARNING:${NC} $1"; }
error() { echo -e "${RED}[$(date '+%H:%M:%S')] ERROR:${NC} $1"; exit 1; }

# ═══════════════════════════════════════════════════════════════════════════════
# SYSTEM CHECK
# ═══════════════════════════════════════════════════════════════════════════════

log "Checking system requirements..."

# Check if running as root
if [ "$EUID" -ne 0 ]; then
    warn "Not running as root. Some commands may fail."
fi

# Check for NVIDIA GPU
if ! command -v nvidia-smi &> /dev/null; then
    error "nvidia-smi not found. Is this a GPU instance?"
fi

GPU_INFO=$(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader)
log "Detected GPU: $GPU_INFO"

GPU_MEM=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits | head -1 | tr -d ' ')
log "GPU Memory: ${GPU_MEM}MB"

# Recommend model based on VRAM
if [ "$GPU_MEM" -lt 20000 ]; then
    warn "GPU has less than 20GB VRAM. Recommend using 7B model or AWQ quantization."
    if [ "$QUANTIZATION" == "none" ] && [[ "$MODEL" == *"32B"* || "$MODEL" == *"33b"* || "$MODEL" == *"34b"* ]]; then
        warn "Switching to AWQ quantization for large model on small GPU"
        QUANTIZATION="awq"
    fi
fi

# ═══════════════════════════════════════════════════════════════════════════════
# INSTALL DEPENDENCIES
# ═══════════════════════════════════════════════════════════════════════════════

log "Installing system dependencies..."

apt-get update -qq
apt-get install -y -qq \
    python3-pip \
    python3-venv \
    git \
    curl \
    wget \
    htop \
    nvtop \
    tmux \
    jq

# ═══════════════════════════════════════════════════════════════════════════════
# CREATE VIRTUAL ENVIRONMENT
# ═══════════════════════════════════════════════════════════════════════════════

log "Setting up Python environment..."

INSTALL_DIR="/opt/vllm-server"
mkdir -p "$INSTALL_DIR"
cd "$INSTALL_DIR"

python3 -m venv venv
source venv/bin/activate

pip install --upgrade pip wheel setuptools

# ═══════════════════════════════════════════════════════════════════════════════
# INSTALL VLLM
# ═══════════════════════════════════════════════════════════════════════════════

log "Installing vLLM (this takes a few minutes)..."

# vLLM with CUDA support
pip install vllm

# Also install for AWQ/GPTQ if needed
if [ "$QUANTIZATION" == "awq" ]; then
    pip install autoawq
elif [ "$QUANTIZATION" == "gptq" ]; then
    pip install auto-gptq
fi

# HuggingFace CLI for model downloads
pip install huggingface_hub

# ═══════════════════════════════════════════════════════════════════════════════
# LOGIN TO HUGGINGFACE (if token provided)
# ═══════════════════════════════════════════════════════════════════════════════

if [ -n "$HF_TOKEN" ]; then
    log "Logging into HuggingFace..."
    huggingface-cli login --token "$HF_TOKEN"
fi

# ═══════════════════════════════════════════════════════════════════════════════
# CREATE STARTUP SCRIPT
# ═══════════════════════════════════════════════════════════════════════════════

log "Creating startup script..."

cat > "$INSTALL_DIR/start.sh" << 'STARTSCRIPT'
#!/bin/bash
set -e

cd /opt/vllm-server
source venv/bin/activate

# Configuration
MODEL="${MODEL:-Qwen/Qwen2.5-Coder-32B-Instruct}"
HOST="${HOST:-0.0.0.0}"
PORT="${PORT:-8000}"
MAX_MODEL_LEN="${MAX_MODEL_LEN:-16384}"
TENSOR_PARALLEL="${TENSOR_PARALLEL:-1}"
QUANTIZATION="${QUANTIZATION:-none}"
API_KEY="${API_KEY:-}"

# Build command
CMD="python -m vllm.entrypoints.openai.api_server"
CMD="$CMD --model $MODEL"
CMD="$CMD --host $HOST"
CMD="$CMD --port $PORT"
CMD="$CMD --max-model-len $MAX_MODEL_LEN"
CMD="$CMD --tensor-parallel-size $TENSOR_PARALLEL"
CMD="$CMD --trust-remote-code"
CMD="$CMD --dtype auto"

# Add quantization if specified
if [ "$QUANTIZATION" == "awq" ]; then
    CMD="$CMD --quantization awq"
elif [ "$QUANTIZATION" == "gptq" ]; then
    CMD="$CMD --quantization gptq"
fi

# Add API key if specified
if [ -n "$API_KEY" ]; then
    CMD="$CMD --api-key $API_KEY"
fi

echo "Starting vLLM server..."
echo "Model: $MODEL"
echo "Endpoint: http://$HOST:$PORT/v1"
echo ""
echo "Command: $CMD"
echo ""

exec $CMD
STARTSCRIPT

chmod +x "$INSTALL_DIR/start.sh"

# Write current config to env file
cat > "$INSTALL_DIR/.env" << EOF
MODEL="$MODEL"
HOST="$HOST"
PORT="$PORT"
MAX_MODEL_LEN="$MAX_MODEL_LEN"
TENSOR_PARALLEL="$TENSOR_PARALLEL"
QUANTIZATION="$QUANTIZATION"
API_KEY="$API_KEY"
EOF

# ═══════════════════════════════════════════════════════════════════════════════
# CREATE SYSTEMD SERVICE
# ═══════════════════════════════════════════════════════════════════════════════

log "Creating systemd service..."

cat > /etc/systemd/system/vllm.service << EOF
[Unit]
Description=vLLM OpenAI-compatible API Server
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=/opt/vllm-server
EnvironmentFile=/opt/vllm-server/.env
ExecStart=/opt/vllm-server/start.sh
Restart=always
RestartSec=10

# GPU access
Environment="CUDA_VISIBLE_DEVICES=0"

# Logging
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable vllm

# ═══════════════════════════════════════════════════════════════════════════════
# CREATE HELPER SCRIPTS
# ═══════════════════════════════════════════════════════════════════════════════

log "Creating helper scripts..."

# Status script
cat > /usr/local/bin/vllm-status << 'EOF'
#!/bin/bash
echo "=== vLLM Server Status ==="
systemctl status vllm --no-pager
echo ""
echo "=== GPU Status ==="
nvidia-smi
echo ""
echo "=== Test Endpoint ==="
curl -s http://localhost:8000/v1/models | jq .
EOF
chmod +x /usr/local/bin/vllm-status

# Logs script
cat > /usr/local/bin/vllm-logs << 'EOF'
#!/bin/bash
journalctl -u vllm -f
EOF
chmod +x /usr/local/bin/vllm-logs

# Test script
cat > /usr/local/bin/vllm-test << 'EOF'
#!/bin/bash
echo "Testing code generation..."
curl -s http://localhost:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "'"$(cat /opt/vllm-server/.env | grep MODEL | cut -d'"' -f2)"'",
    "messages": [
      {"role": "user", "content": "Write a Python function to calculate fibonacci numbers"}
    ],
    "max_tokens": 500,
    "temperature": 0.1
  }' | jq -r '.choices[0].message.content'
EOF
chmod +x /usr/local/bin/vllm-test

# Restart script
cat > /usr/local/bin/vllm-restart << 'EOF'
#!/bin/bash
systemctl restart vllm
echo "vLLM server restarted. Waiting for model to load..."
sleep 5
vllm-status
EOF
chmod +x /usr/local/bin/vllm-restart

# Change model script
cat > /usr/local/bin/vllm-model << 'EOF'
#!/bin/bash
if [ -z "$1" ]; then
    echo "Usage: vllm-model <model-name>"
    echo ""
    echo "Examples:"
    echo "  vllm-model Qwen/Qwen2.5-Coder-32B-Instruct"
    echo "  vllm-model deepseek-ai/deepseek-coder-33b-instruct"
    echo "  vllm-model codellama/CodeLlama-34b-Instruct-hf"
    echo "  vllm-model Qwen/Qwen2.5-Coder-7B-Instruct"
    exit 1
fi

sed -i "s|^MODEL=.*|MODEL=\"$1\"|" /opt/vllm-server/.env
echo "Model changed to: $1"
echo "Restarting server..."
systemctl restart vllm
EOF
chmod +x /usr/local/bin/vllm-model

# ═══════════════════════════════════════════════════════════════════════════════
# CONFIGURE FIREWALL
# ═══════════════════════════════════════════════════════════════════════════════

log "Configuring firewall..."

if command -v ufw &> /dev/null; then
    ufw allow 8000/tcp
    ufw allow 22/tcp
    echo "y" | ufw enable || true
fi

# ═══════════════════════════════════════════════════════════════════════════════
# START SERVER
# ═══════════════════════════════════════════════════════════════════════════════

log "Starting vLLM server..."

systemctl start vllm

# Wait for server to be ready
log "Waiting for model to load (this can take 2-5 minutes for large models)..."

for i in {1..60}; do
    if curl -s http://localhost:8000/v1/models > /dev/null 2>&1; then
        break
    fi
    echo -n "."
    sleep 5
done
echo ""

# ═══════════════════════════════════════════════════════════════════════════════
# PRINT SUCCESS MESSAGE
# ═══════════════════════════════════════════════════════════════════════════════

PUBLIC_IP=$(curl -s ifconfig.me || echo "YOUR_IP")

echo ""
echo -e "${GREEN}═══════════════════════════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}   vLLM Server Installation Complete!${NC}"
echo -e "${GREEN}═══════════════════════════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "   ${BLUE}Model:${NC}    $MODEL"
echo -e "   ${BLUE}Endpoint:${NC} http://$PUBLIC_IP:$PORT/v1"
echo ""
echo -e "   ${YELLOW}Configure OpenCode/Cursor/Continue:${NC}"
echo ""
echo "   Base URL:  http://$PUBLIC_IP:$PORT/v1"
echo "   Model:     $MODEL"
echo "   API Key:   ${API_KEY:-not required}"
echo ""
echo -e "   ${YELLOW}Helper Commands:${NC}"
echo ""
echo "   vllm-status   - Check server status"
echo "   vllm-logs     - View server logs"
echo "   vllm-test     - Test code generation"
echo "   vllm-restart  - Restart server"
echo "   vllm-model    - Change model"
echo ""
echo -e "   ${YELLOW}Test with curl:${NC}"
echo ""
echo "   curl http://$PUBLIC_IP:$PORT/v1/models"
echo ""
echo -e "${GREEN}═══════════════════════════════════════════════════════════════════════════════${NC}"

# Quick test
echo ""
log "Running quick test..."
sleep 10
vllm-test || warn "Test failed - server may still be loading. Run 'vllm-test' again in a minute."
