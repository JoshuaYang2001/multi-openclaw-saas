#!/usr/bin/env bash
# ─── OpenClaw 多租户管理 CLI ───
# 用法: ./scripts/manage.sh <command> [options]
set -euo pipefail

# ─── 路径 ─────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TENANTS_DIR="$PROJECT_DIR/tenants"
TEMPLATES_DIR="$PROJECT_DIR/templates"
BACKUPS_DIR="$PROJECT_DIR/backups"

# ─── 加载 .env ────────────────────────────────────
if [[ -f "$PROJECT_DIR/.env" ]]; then
    set -a
    source "$PROJECT_DIR/.env"
    set +a
fi

# ─── 颜色 ─────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

log_info()    { echo -e "${BLUE}ℹ${NC}  $*"; }
log_success() { echo -e "${GREEN}✅${NC} $*"; }
log_error()   { echo -e "${RED}❌${NC} $*" >&2; }
log_warn()    { echo -e "${YELLOW}⚠️${NC}  $*"; }

# ─── 工具函数 ─────────────────────────────────────

# 检查租户是否存在
tenant_exists() {
    [[ -d "$TENANTS_DIR/$1" ]]
}

# 获取租户信息
get_tenant_port() {
    local tenant_dir="$TENANTS_DIR/$1"
    if [[ -f "$tenant_dir/.env" ]]; then
        grep '^PORT=' "$tenant_dir/.env" 2>/dev/null | cut -d= -f2
    fi
}

get_tenant_bot_name() {
    local tenant_dir="$TENANTS_DIR/$1"
    if [[ -f "$tenant_dir/.env" ]]; then
        grep '^BOT_NAME=' "$tenant_dir/.env" 2>/dev/null | cut -d= -f2-
    fi
}

get_tenant_created() {
    local tenant_dir="$TENANTS_DIR/$1"
    if [[ -f "$tenant_dir/.env" ]]; then
        grep '^CREATED_AT=' "$tenant_dir/.env" 2>/dev/null | cut -d= -f2-
    fi
}

# 获取容器状态
get_container_status() {
    local container_name="openclaw-$1"
    if docker ps --format '{{.Names}}' 2>/dev/null | grep -q "^${container_name}$"; then
        echo "running"
    elif docker ps -a --format '{{.Names}}' 2>/dev/null | grep -q "^${container_name}$"; then
        echo "stopped"
    else
        echo "not_created"
    fi
}

# 获取容器运行时间
get_container_uptime() {
    local container_name="openclaw-$1"
    docker ps --format '{{.Status}}' --filter "name=^${container_name}$" 2>/dev/null | head -1
}

# 自动分配端口（从 18001 开始，找空闲的）
allocate_port() {
    local port=18001
    local used_ports=()

    # 收集已用端口
    if [[ -d "$TENANTS_DIR" ]]; then
        for env_file in "$TENANTS_DIR"/*/.env; do
            if [[ -f "$env_file" ]]; then
                local p
                p=$(grep '^PORT=' "$env_file" 2>/dev/null | cut -d= -f2)
                if [[ -n "$p" ]]; then
                    used_ports+=("$p")
                fi
            fi
        done
    fi

    # 找空闲端口
    while true; do
        local in_use=false
        for p in "${used_ports[@]+"${used_ports[@]}"}"; do
            if [[ "$p" == "$port" ]]; then
                in_use=true
                break
            fi
        done
        if [[ "$in_use" == "false" ]]; then
            echo "$port"
            return
        fi
        port=$((port + 1))
    done
}

# 列出所有租户 ID
list_tenant_ids() {
    if [[ -d "$TENANTS_DIR" ]]; then
        for d in "$TENANTS_DIR"/*/; do
            if [[ -f "${d}.env" ]]; then
                basename "$d"
            fi
        done
    fi
}

# sed 替换（兼容 macOS 和 Linux）
safe_sed() {
    if [[ "$(uname)" == "Darwin" ]]; then
        sed -i '' "$@"
    else
        sed -i "$@"
    fi
}

# ─── 命令：create ─────────────────────────────────

cmd_create() {
    local tenant_id=""
    local feishu_app_id=""
    local feishu_app_secret=""
    local bot_name="AI助手"
    local model="${DEFAULT_MODEL:-anthropic/claude-sonnet-4-5}"
    local port=""

    # 解析参数
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --feishu-app-id)    feishu_app_id="$2"; shift 2 ;;
            --feishu-app-secret) feishu_app_secret="$2"; shift 2 ;;
            --bot-name)         bot_name="$2"; shift 2 ;;
            --model)            model="$2"; shift 2 ;;
            --port)             port="$2"; shift 2 ;;
            -*)                 log_error "未知选项: $1"; exit 1 ;;
            *)
                if [[ -z "$tenant_id" ]]; then
                    tenant_id="$1"; shift
                else
                    log_error "多余的参数: $1"; exit 1
                fi
                ;;
        esac
    done

    # 验证必填参数
    if [[ -z "$tenant_id" ]]; then
        echo -e "${BOLD}用法:${NC} manage.sh create <tenant_id> --feishu-app-id <id> --feishu-app-secret <secret> [--bot-name <name>]"
        exit 1
    fi
    if [[ -z "$feishu_app_id" || -z "$feishu_app_secret" ]]; then
        log_error "缺少飞书凭证。需要 --feishu-app-id 和 --feishu-app-secret"
        exit 1
    fi

    # 检查是否已存在
    if tenant_exists "$tenant_id"; then
        log_error "租户 '$tenant_id' 已存在"
        exit 1
    fi

    # 分配端口
    if [[ -z "$port" ]]; then
        port=$(allocate_port)
    fi

    # 生成 token
    local gateway_token
    gateway_token=$(openssl rand -hex 24)

    local created_at
    created_at=$(date '+%Y-%m-%d %H:%M:%S')

    local tenant_dir="$TENANTS_DIR/$tenant_id"

    echo ""
    log_info "创建租户: ${BOLD}$tenant_id${NC}"
    log_info "飞书 Bot:  $bot_name"
    log_info "端口:      $port"
    log_info "模型:      $model"
    echo ""

    # 创建目录结构
    mkdir -p "$tenant_dir/config/workspace"

    # 写入租户 .env
    cat > "$tenant_dir/.env" <<EOF
TENANT_ID=$tenant_id
PORT=$port
GATEWAY_TOKEN=$gateway_token
FEISHU_APP_ID=$feishu_app_id
FEISHU_APP_SECRET=$feishu_app_secret
BOT_NAME=$bot_name
MODEL=$model
CREATED_AT=$created_at
LLM_API_BASE_URL=${LLM_API_BASE_URL:-}
LLM_API_KEY=${LLM_API_KEY:-请填入 API_KEY}
EOF

    # 复制并替换模板：docker-compose.yml
    cp "$TEMPLATES_DIR/docker-compose.tenant.yml" "$tenant_dir/docker-compose.yml"
    safe_sed "s|__TENANT_ID__|$tenant_id|g"       "$tenant_dir/docker-compose.yml"
    safe_sed "s|__PORT__|$port|g"                  "$tenant_dir/docker-compose.yml"
    safe_sed "s|__GATEWAY_TOKEN__|$gateway_token|g" "$tenant_dir/docker-compose.yml"

    # 复制并替换模板：openclaw.json
    cp "$TEMPLATES_DIR/openclaw.json" "$tenant_dir/config/openclaw.json"
    safe_sed "s|__MODEL__|$model|g"                  "$tenant_dir/config/openclaw.json"
    safe_sed "s|__FEISHU_APP_ID__|$feishu_app_id|g"  "$tenant_dir/config/openclaw.json"
    safe_sed "s|__FEISHU_APP_SECRET__|$feishu_app_secret|g" "$tenant_dir/config/openclaw.json"
    safe_sed "s|__BOT_NAME__|$bot_name|g"            "$tenant_dir/config/openclaw.json"
    safe_sed "s|__GATEWAY_TOKEN__|$gateway_token|g"  "$tenant_dir/config/openclaw.json"
    safe_sed "s|__LLM_API_BASE_URL__|${LLM_API_BASE_URL:-}|g" "$tenant_dir/config/openclaw.json"
    safe_sed "s|__LLM_API_KEY__|${LLM_API_KEY:-}|g"  "$tenant_dir/config/openclaw.json"

    # 复制 workspace 文件
    cp "$TEMPLATES_DIR/SOUL.md"   "$tenant_dir/config/workspace/SOUL.md"
    cp "$TEMPLATES_DIR/AGENTS.md" "$tenant_dir/config/workspace/AGENTS.md"
    cp "$TEMPLATES_DIR/USER.md"   "$tenant_dir/config/workspace/USER.md"

    safe_sed "s|__BOT_NAME__|$bot_name|g"    "$tenant_dir/config/workspace/SOUL.md"
    safe_sed "s|__TENANT_ID__|$tenant_id|g"  "$tenant_dir/config/workspace/USER.md"
    safe_sed "s|__BOT_NAME__|$bot_name|g"    "$tenant_dir/config/workspace/USER.md"
    safe_sed "s|__CREATED_AT__|$created_at|g" "$tenant_dir/config/workspace/USER.md"

    # 启动容器
    log_info "启动容器..."
    if cd "$tenant_dir" && docker compose up -d 2>/dev/null; then
        echo ""
        log_success "租户 ${BOLD}$tenant_id${NC} 创建成功！"
        echo ""
        echo -e "  ${DIM}租户 ID:${NC}       $tenant_id"
        echo -e "  ${DIM}端口:${NC}          $port"
        echo -e "  ${DIM}Bot 名称:${NC}      $bot_name"
        echo -e "  ${DIM}Gateway Token:${NC} $gateway_token"
        echo -e "  ${DIM}配置目录:${NC}      $tenant_dir"
        echo ""
        echo -e "  ${CYAN}📋 下一步:${NC}"
        echo "     1. 在飞书开放平台配置 Bot 事件订阅（WebSocket 长连接）"
        echo "     2. 将 Bot 添加到客户的飞书群"
        echo "     3. 在群中 @Bot 发送消息测试"
        echo ""
    else
        log_warn "容器启动失败（可能是 Docker 未运行或镜像未拉取）"
        log_info "配置文件已创建，稍后可用以下命令启动："
        echo "     cd $tenant_dir && docker compose up -d"
        echo ""
    fi
}

# ─── 命令：remove ─────────────────────────────────

cmd_remove() {
    local tenant_id="$1"
    local force=false

    shift || true
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --force|-f) force=true; shift ;;
            *) shift ;;
        esac
    done

    if [[ -z "$tenant_id" ]]; then
        log_error "用法: manage.sh remove <tenant_id> [--force]"
        exit 1
    fi

    if ! tenant_exists "$tenant_id"; then
        log_error "租户 '$tenant_id' 不存在"
        exit 1
    fi

    local tenant_dir="$TENANTS_DIR/$tenant_id"

    # 确认
    if [[ "$force" != "true" ]]; then
        echo -e "${YELLOW}⚠️  即将删除租户 '${BOLD}$tenant_id${NC}${YELLOW}'，包括所有数据和配置！${NC}"
        read -r -p "确认删除？(输入 yes 确认): " confirm
        if [[ "$confirm" != "yes" ]]; then
            log_info "已取消"
            return
        fi
    fi

    # 停止容器
    log_info "停止容器..."
    cd "$tenant_dir" && docker compose down 2>/dev/null || true

    # 移到 .trash（可恢复）
    local trash_dir="$PROJECT_DIR/.trash"
    mkdir -p "$trash_dir"
    local timestamp
    timestamp=$(date '+%Y%m%d_%H%M%S')
    mv "$tenant_dir" "$trash_dir/${tenant_id}_${timestamp}"

    log_success "租户 '$tenant_id' 已删除（备份在 .trash/${tenant_id}_${timestamp}）"
}

# ─── 命令：list ───────────────────────────────────

cmd_list() {
    local show_status=false
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --status|-s) show_status=true; shift ;;
            *) shift ;;
        esac
    done

    local ids
    ids=$(list_tenant_ids)

    if [[ -z "$ids" ]]; then
        log_info "暂无租户。使用 ${BOLD}manage.sh create${NC} 创建。"
        return
    fi

    echo ""
    if [[ "$show_status" == "true" ]]; then
        printf "  ${BOLD}%-20s %-12s %-8s %-20s %-20s${NC}\n" "租户 ID" "状态" "端口" "Bot 名称" "创建时间"
        printf "  %-20s %-12s %-8s %-20s %-20s\n" "────────────" "──────" "────" "──────────" "──────────"
    else
        printf "  ${BOLD}%-20s %-8s %-20s %-20s${NC}\n" "租户 ID" "端口" "Bot 名称" "创建时间"
        printf "  %-20s %-8s %-20s %-20s\n" "────────────" "────" "──────────" "──────────"
    fi

    echo "$ids" | while read -r tid; do
        local port
        port=$(get_tenant_port "$tid")
        local bot_name
        bot_name=$(get_tenant_bot_name "$tid")
        local created
        created=$(get_tenant_created "$tid")

        if [[ "$show_status" == "true" ]]; then
            local status
            status=$(get_container_status "$tid")
            local status_display
            case "$status" in
                running)     status_display="${GREEN}● 运行中${NC}" ;;
                stopped)     status_display="${RED}● 已停止${NC}" ;;
                not_created) status_display="${DIM}○ 未创建${NC}" ;;
            esac
            printf "  %-20s ${status_display}$(printf '%*s' $((12 - 8)) '') %-8s %-20s %-20s\n" \
                "$tid" "$port" "$bot_name" "$created"
        else
            printf "  %-20s %-8s %-20s %-20s\n" "$tid" "$port" "$bot_name" "$created"
        fi
    done
    echo ""
    echo -e "  ${DIM}共 $(echo "$ids" | wc -l | tr -d ' ') 个租户${NC}"
    echo ""
}

# ─── 命令：start / stop / restart ─────────────────

cmd_lifecycle() {
    local action="$1"
    local target="${2:-}"

    if [[ -z "$target" ]]; then
        log_error "用法: manage.sh $action <tenant_id|all>"
        exit 1
    fi

    local compose_action
    case "$action" in
        start)   compose_action="up -d" ;;
        stop)    compose_action="down" ;;
        restart) compose_action="restart" ;;
    esac

    if [[ "$target" == "all" ]]; then
        local ids
        ids=$(list_tenant_ids)
        if [[ -z "$ids" ]]; then
            log_info "暂无租户"
            return
        fi
        echo "$ids" | while read -r tid; do
            log_info "${action}: $tid"
            cd "$TENANTS_DIR/$tid" && docker compose $compose_action 2>/dev/null && \
                log_success "$tid ${action} 完成" || \
                log_error "$tid ${action} 失败"
        done
    else
        if ! tenant_exists "$target"; then
            log_error "租户 '$target' 不存在"
            exit 1
        fi
        log_info "${action}: $target"
        cd "$TENANTS_DIR/$target" && docker compose $compose_action 2>/dev/null && \
            log_success "$target ${action} 完成" || \
            log_error "$target ${action} 失败"
    fi
}

# ─── 命令：logs ───────────────────────────────────

cmd_logs() {
    local tenant_id="$1"
    shift || true
    local follow=false

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --follow|-f) follow=true; shift ;;
            *) shift ;;
        esac
    done

    if [[ -z "$tenant_id" ]]; then
        log_error "用法: manage.sh logs <tenant_id> [--follow]"
        exit 1
    fi

    if ! tenant_exists "$tenant_id"; then
        log_error "租户 '$tenant_id' 不存在"
        exit 1
    fi

    local flags=""
    if [[ "$follow" == "true" ]]; then
        flags="-f"
    else
        flags="--tail=100"
    fi

    cd "$TENANTS_DIR/$tenant_id" && docker compose logs $flags
}

# ─── 命令：status ─────────────────────────────────

cmd_status() {
    local tenant_id="$1"

    if [[ -z "$tenant_id" ]]; then
        log_error "用法: manage.sh status <tenant_id>"
        exit 1
    fi

    if ! tenant_exists "$tenant_id"; then
        log_error "租户 '$tenant_id' 不存在"
        exit 1
    fi

    local port
    port=$(get_tenant_port "$tenant_id")
    local bot_name
    bot_name=$(get_tenant_bot_name "$tenant_id")
    local created
    created=$(get_tenant_created "$tenant_id")
    local status
    status=$(get_container_status "$tenant_id")
    local uptime
    uptime=$(get_container_uptime "$tenant_id")

    echo ""
    echo -e "  ${BOLD}租户: $tenant_id${NC}"
    echo -e "  ──────────────────────────"

    case "$status" in
        running)     echo -e "  状态:      ${GREEN}● 运行中${NC}" ;;
        stopped)     echo -e "  状态:      ${RED}● 已停止${NC}" ;;
        not_created) echo -e "  状态:      ${DIM}○ 容器未创建${NC}" ;;
    esac

    echo -e "  端口:      $port"
    echo -e "  Bot 名称:  $bot_name"
    echo -e "  创建时间:  $created"

    if [[ -n "$uptime" ]]; then
        echo -e "  运行状态:  $uptime"
    fi

    # 容器资源
    local container_name="openclaw-$tenant_id"
    if [[ "$status" == "running" ]]; then
        local stats
        stats=$(docker stats --no-stream --format "CPU: {{.CPUPerc}} | MEM: {{.MemUsage}}" "$container_name" 2>/dev/null || echo "")
        if [[ -n "$stats" ]]; then
            echo -e "  资源占用:  $stats"
        fi
    fi

    echo ""
}

# ─── 命令：shell ──────────────────────────────────

cmd_shell() {
    local tenant_id="$1"

    if [[ -z "$tenant_id" ]]; then
        log_error "用法: manage.sh shell <tenant_id>"
        exit 1
    fi

    if ! tenant_exists "$tenant_id"; then
        log_error "租户 '$tenant_id' 不存在"
        exit 1
    fi

    local container_name="openclaw-$tenant_id"
    log_info "进入容器 $container_name ..."
    docker exec -it "$container_name" /bin/bash || docker exec -it "$container_name" /bin/sh
}

# ─── 命令：backup ─────────────────────────────────

cmd_backup() {
    local tenant_id="$1"

    if [[ -z "$tenant_id" ]]; then
        log_error "用法: manage.sh backup <tenant_id>"
        exit 1
    fi

    if ! tenant_exists "$tenant_id"; then
        log_error "租户 '$tenant_id' 不存在"
        exit 1
    fi

    mkdir -p "$BACKUPS_DIR"
    local timestamp
    timestamp=$(date '+%Y%m%d_%H%M%S')
    local backup_file="$BACKUPS_DIR/${tenant_id}_${timestamp}.tar.gz"

    log_info "备份 $tenant_id → $backup_file"
    tar -czf "$backup_file" -C "$TENANTS_DIR" "$tenant_id"
    log_success "备份完成: $backup_file ($(du -h "$backup_file" | cut -f1))"
}

# ─── 命令：config ─────────────────────────────────

cmd_config() {
    local tenant_id="$1"

    if [[ -z "$tenant_id" ]]; then
        log_error "用法: manage.sh config <tenant_id>"
        exit 1
    fi

    if ! tenant_exists "$tenant_id"; then
        log_error "租户 '$tenant_id' 不存在"
        exit 1
    fi

    local config_file="$TENANTS_DIR/$tenant_id/config/openclaw.json"
    if [[ -f "$config_file" ]]; then
        ${EDITOR:-vi} "$config_file"
    else
        log_error "配置文件不存在: $config_file"
    fi
}

# ─── 帮助信息 ─────────────────────────────────────

show_help() {
    echo ""
    echo -e "${BOLD}OpenClaw 多租户管理 CLI${NC}"
    echo ""
    echo -e "${BOLD}用法:${NC}"
    echo "  manage.sh <command> [options]"
    echo ""
    echo -e "${BOLD}租户管理:${NC}"
    echo "  create <id> --feishu-app-id <id> --feishu-app-secret <secret>  创建租户"
    echo "                [--bot-name <name>] [--model <model>] [--port <port>]"
    echo "  remove <id> [--force]                                          删除租户"
    echo "  list [--status]                                                列出所有租户"
    echo "  config <id>                                                    编辑配置"
    echo ""
    echo -e "${BOLD}容器操作:${NC}"
    echo "  start <id|all>      启动"
    echo "  stop <id|all>       停止"
    echo "  restart <id|all>    重启"
    echo "  logs <id> [--follow] 查看日志"
    echo "  status <id>         查看状态"
    echo "  shell <id>          进入容器"
    echo ""
    echo -e "${BOLD}数据:${NC}"
    echo "  backup <id>         备份租户数据"
    echo ""
    echo -e "${BOLD}示例:${NC}"
    echo "  manage.sh create acme --feishu-app-id cli_xxx --feishu-app-secret xxx --bot-name ACME助手"
    echo "  manage.sh list --status"
    echo "  manage.sh logs acme --follow"
    echo "  manage.sh restart all"
    echo ""
}

# ─── 主入口 ───────────────────────────────────────

main() {
    local command="${1:-help}"
    shift || true

    case "$command" in
        create)           cmd_create "$@" ;;
        remove|rm|delete) cmd_remove "${1:-}" "${@:2}" ;;
        list|ls)          cmd_list "$@" ;;
        start)            cmd_lifecycle "start" "${1:-}" ;;
        stop)             cmd_lifecycle "stop" "${1:-}" ;;
        restart)          cmd_lifecycle "restart" "${1:-}" ;;
        logs|log)         cmd_logs "${1:-}" "${@:2}" ;;
        status)           cmd_status "${1:-}" ;;
        shell|sh|exec)    cmd_shell "${1:-}" ;;
        backup)           cmd_backup "${1:-}" ;;
        config|cfg)       cmd_config "${1:-}" ;;
        help|--help|-h)   show_help ;;
        *)
            log_error "未知命令: $command"
            show_help
            exit 1
            ;;
    esac
}

main "$@"
