# Self-Hosted Code LLM Configuration Guide

## Quick Start

### 1. Launch Vultr GPU Instance

```
Provider: Vultr Cloud GPU
GPU: NVIDIA A100 40GB (recommended) or A10 24GB
OS: Ubuntu 22.04
Cost: ~$2.50/hr (A100) or ~$1.00/hr (A10)
```

### 2. Run Installation Script

```bash
# SSH into your instance
ssh root@YOUR_VULTR_IP

# Download and run setup
curl -sSL https://raw.githubusercontent.com/YOUR_REPO/setup-code-llm.sh | bash

# Or copy the script and run:
chmod +x setup-code-llm.sh
./setup-code-llm.sh
```

### 3. Wait for Model to Load

First startup downloads the model (~20-60GB) and loads it into GPU memory.
This takes 5-15 minutes depending on model size.

Check status:
```bash
vllm-status
vllm-logs
```

---

## Configure Your IDE

### OpenCode / Claude Code

```bash
# In your .opencode/config.json or environment:
export OPENAI_API_BASE=http://YOUR_VULTR_IP:8000/v1
export OPENAI_API_KEY=dummy  # Not required unless you set one

# Or in config:
{
  "provider": "openai",
  "base_url": "http://YOUR_VULTR_IP:8000/v1",
  "model": "Qwen/Qwen2.5-Coder-32B-Instruct"
}
```

### Continue.dev (VS Code)

Edit `~/.continue/config.json`:

```json
{
  "models": [
    {
      "title": "Self-Hosted Qwen Coder",
      "provider": "openai",
      "model": "Qwen/Qwen2.5-Coder-32B-Instruct",
      "apiBase": "http://YOUR_VULTR_IP:8000/v1",
      "apiKey": "dummy"
    }
  ],
  "tabAutocompleteModel": {
    "title": "Self-Hosted Autocomplete",
    "provider": "openai", 
    "model": "Qwen/Qwen2.5-Coder-32B-Instruct",
    "apiBase": "http://YOUR_VULTR_IP:8000/v1",
    "apiKey": "dummy"
  }
}
```

### Cursor

Settings → Models → Add Custom Model:
```
API Base: http://YOUR_VULTR_IP:8000/v1
Model: Qwen/Qwen2.5-Coder-32B-Instruct
API Key: (leave empty or "dummy")
```

### Aider

```bash
export OPENAI_API_BASE=http://YOUR_VULTR_IP:8000/v1
export OPENAI_API_KEY=dummy

aider --model openai/Qwen/Qwen2.5-Coder-32B-Instruct
```

### Generic OpenAI SDK

```python
from openai import OpenAI

client = OpenAI(
    base_url="http://YOUR_VULTR_IP:8000/v1",
    api_key="dummy"  # Not validated unless you set one
)

response = client.chat.completions.create(
    model="Qwen/Qwen2.5-Coder-32B-Instruct",
    messages=[
        {"role": "user", "content": "Write a Python quicksort implementation"}
    ],
    temperature=0.1,
    max_tokens=2000
)

print(response.choices[0].message.content)
```

---

## Model Options

| Model | Size | VRAM | Quality | Speed |
|-------|------|------|---------|-------|
| `Qwen/Qwen2.5-Coder-32B-Instruct` | 32B | 24GB | ⭐⭐⭐⭐⭐ | Medium |
| `deepseek-ai/deepseek-coder-33b-instruct` | 33B | 24GB | ⭐⭐⭐⭐⭐ | Medium |
| `codellama/CodeLlama-34b-Instruct-hf` | 34B | 24GB | ⭐⭐⭐⭐ | Medium |
| `Qwen/Qwen2.5-Coder-7B-Instruct` | 7B | 8GB | ⭐⭐⭐ | Fast |
| `deepseek-ai/deepseek-coder-6.7b-instruct` | 6.7B | 8GB | ⭐⭐⭐ | Fast |

### Change Model

```bash
vllm-model Qwen/Qwen2.5-Coder-7B-Instruct
# Server will restart and load new model
```

---

## API Endpoints

The server exposes OpenAI-compatible endpoints:

```
GET  /v1/models              - List available models
POST /v1/completions         - Text completion
POST /v1/chat/completions    - Chat completion (recommended)
```

### Test Endpoints

```bash
# List models
curl http://YOUR_IP:8000/v1/models | jq .

# Chat completion
curl http://YOUR_IP:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "Qwen/Qwen2.5-Coder-32B-Instruct",
    "messages": [{"role": "user", "content": "Write hello world in Rust"}],
    "max_tokens": 500
  }'

# Streaming
curl http://YOUR_IP:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "Qwen/Qwen2.5-Coder-32B-Instruct",
    "messages": [{"role": "user", "content": "Explain async/await in Python"}],
    "stream": true
  }'
```

---

## Performance Tuning

### Increase Context Length

Edit `/opt/vllm-server/.env`:
```bash
MAX_MODEL_LEN="32768"  # 32K context
```

Then restart:
```bash
vllm-restart
```

### Enable Quantization (Save VRAM)

For AWQ quantization (4-bit, ~4x less VRAM):
```bash
# Edit /opt/vllm-server/.env
QUANTIZATION="awq"
MODEL="TheBloke/Qwen2.5-Coder-32B-Instruct-AWQ"
```

### Multi-GPU

If you have multiple GPUs:
```bash
# Edit /opt/vllm-server/.env
TENSOR_PARALLEL="2"  # Use 2 GPUs
```

---

## Security

### Add API Key

```bash
# Edit /opt/vllm-server/.env
API_KEY="your-secret-key-here"

# Restart
vllm-restart
```

Then configure your client:
```python
client = OpenAI(
    base_url="http://YOUR_IP:8000/v1",
    api_key="your-secret-key-here"
)
```

### Firewall

The setup script configures UFW to only allow ports 22 and 8000.
For additional security, restrict to your IP:

```bash
ufw delete allow 8000
ufw allow from YOUR_HOME_IP to any port 8000
```

---

## Troubleshooting

### Server won't start

```bash
# Check logs
vllm-logs

# Common issues:
# - Out of GPU memory: Use smaller model or enable quantization
# - Model download failed: Check HF_TOKEN if model is gated
```

### Slow responses

```bash
# Check GPU utilization
nvidia-smi

# If GPU util is low, check for CPU bottleneck
htop
```

### Out of memory

```bash
# Switch to smaller model
vllm-model Qwen/Qwen2.5-Coder-7B-Instruct

# Or enable quantization
# Edit /opt/vllm-server/.env
QUANTIZATION="awq"
```

### Connection refused

```bash
# Check if server is running
systemctl status vllm

# Check firewall
ufw status

# Check if port is listening
netstat -tlnp | grep 8000
```

---

## Cost Optimization

### Spot/Preemptible Instances

Vultr doesn't have spot instances, but you can:
1. Stop the instance when not using it
2. Use a smaller GPU (A10) for development
3. Scale up to A100 only for heavy work

### Auto-shutdown

Add to crontab to shut down after idle:
```bash
# Shutdown if no requests in 2 hours
0 * * * * /usr/local/bin/check-idle.sh
```

---

## Quick Reference

| Command | Description |
|---------|-------------|
| `vllm-status` | Check server status and GPU |
| `vllm-logs` | View server logs |
| `vllm-test` | Test code generation |
| `vllm-restart` | Restart server |
| `vllm-model <name>` | Change model |
| `systemctl stop vllm` | Stop server |
| `systemctl start vllm` | Start server |
