#!/usr/bin/env bash
# ─── 服务器初始化脚本 ───
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m'

echo ""
echo -e "${BOLD}🦞 OpenClaw 多租户 SaaS - 服务器初始化${NC}"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

# 检查 Docker
echo -e "${BLUE}[1/5]${NC} 检查 Docker..."
if command -v docker &>/dev/null; then
    echo -e "  ${GREEN}✓${NC} Docker $(docker --version | grep -oP '\d+\.\d+\.\d+' | head -1)"
else
    echo -e "  ${RED}✗${NC} Docker 未安装"
    echo "  请先安装 Docker: https://docs.docker.com/get-docker/"
    exit 1
fi

# 检查 Docker Compose
echo -e "${BLUE}[2/5]${NC} 检查 Docker Compose..."
if docker compose version &>/dev/null; then
    echo -e "  ${GREEN}✓${NC} Docker Compose $(docker compose version --short 2>/dev/null || echo 'v2')"
else
    echo -e "  ${RED}✗${NC} Docker Compose 未安装"
    echo "  Docker Desktop 自带 Compose v2，或单独安装。"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# 创建目录
echo -e "${BLUE}[3/5]${NC} 创建目录结构..."
mkdir -p "$PROJECT_DIR"/{tenants,backups}
echo -e "  ${GREEN}✓${NC} tenants/"
echo -e "  ${GREEN}✓${NC} backups/"

# 创建 .env
echo -e "${BLUE}[4/5]${NC} 配置环境变量..."
if [[ -f "$PROJECT_DIR/.env" ]]; then
    echo -e "  ${YELLOW}!${NC} .env 已存在，跳过"
else
    cp "$PROJECT_DIR/.env.example" "$PROJECT_DIR/.env"
    echo -e "  ${GREEN}✓${NC} 已创建 .env（从 .env.example 复制）"
fi

# 设置脚本权限
echo -e "${BLUE}[5/5]${NC} 设置脚本权限..."
chmod +x "$PROJECT_DIR/scripts/"*.sh
echo -e "  ${GREEN}✓${NC} scripts/*.sh"

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo -e "${GREEN}✅ 初始化完成！${NC}"
echo ""
echo -e "${BOLD}下一步:${NC}"
echo ""
echo "  1. 编辑 .env 填入你的 API Key:"
echo -e "     ${BLUE}vi $PROJECT_DIR/.env${NC}"
echo ""
echo "  2. 创建第一个租户:"
echo -e "     ${BLUE}./scripts/manage.sh create demo \\${NC}"
echo -e "     ${BLUE}  --feishu-app-id cli_xxx \\${NC}"
echo -e "     ${BLUE}  --feishu-app-secret xxx \\${NC}"
echo -e "     ${BLUE}  --bot-name 测试助手${NC}"
echo ""
echo "  3. 查看租户列表:"
echo -e "     ${BLUE}./scripts/manage.sh list --status${NC}"
echo ""
