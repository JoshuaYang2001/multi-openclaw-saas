# OpenClaw 多租户 SaaS 平台

一台服务器，多个 AI 助手，每个客户独立隔离。

```
┌──────────────────────────── 服务器 ────────────────────────────┐
│                                                                 │
│  ┌─ 管理面板 (8080) ──────────────────────────────────────┐    │
│  │  创建 / 停止 / 删除租户 · 状态监控 · 用量统计          │    │
│  └────────────────────────────────────────────────────────┘    │
│                                                                 │
│  ┌─ tenant-A ──────┐  ┌─ tenant-B ──────┐  ┌─ tenant-C ──┐   │
│  │ OpenClaw (18001) │  │ OpenClaw (18002) │  │    (18003)   │   │
│  │ 飞书Bot: ACME助手│  │ 飞书Bot: XYZ    │  │  Startup助手 │   │
│  │ 客户A的飞书群    │  │ 客户B的飞书群    │  │ 客户C的飞书群│   │
│  └─────────────────┘  └─────────────────┘  └──────────────┘   │
│                                                                 │
│  每个容器: ~300MB 内存 · 独立配置 · 独立对话历史               │
└─────────────────────────────────────────────────────────────────┘
```

## 环境要求

- Docker + Docker Compose v2
- bash, openssl, jq (可选)
- 一个 LLM API Key（Qwen 3.5/DeepSeek/Anthropic 等）
- 每个客户需要一个飞书 Bot（在飞书开放平台创建）

## 快速开始

### 1. 初始化

```bash
git clone <this-repo> openclaw-saas
cd openclaw-saas
make init
```

### 2. 配置 LLM

```bash
vi .env
```

填入你的 LLM 配置：

**Qwen 3.5（阿里云 DashScope）**：
```bash
LLM_API_BASE_URL=https://dashscope.aliyuncs.com/compatible-mode/v1
LLM_API_KEY=sk-xxxxx
DEFAULT_MODEL=qwen3.5-coder-plus
```

**DeepSeek**：
```bash
LLM_API_BASE_URL=https://api.deepseek.com/v1
LLM_API_KEY=sk-xxxxx
DEFAULT_MODEL=deepseek-chat
```

**Anthropic**：
```bash
LLM_API_BASE_URL=https://api.anthropic.com/v1
LLM_API_KEY=sk-ant-xxxxx
DEFAULT_MODEL=claude-sonnet-4-5
```

### 3. 创建第一个租户

```bash
# 交互式创建
make create

# 或命令行创建
./scripts/manage.sh create acme-corp \
  --feishu-app-id cli_xxxx \
  --feishu-app-secret xxxxx \
  --bot-name "ACME智能助手"
```

创建完成后：
1. 在[飞书开放平台](https://open.feishu.cn/app)配置 Bot 的事件订阅（选 WebSocket 长连接）
2. 添加事件 `im.message.receive_v1`
3. 将 Bot 添加到客户的飞书群
4. 在群中 @Bot 发消息测试

## 管理命令

```bash
# ─── 租户管理 ───
./scripts/manage.sh create <id> --feishu-app-id <id> --feishu-app-secret <secret> --bot-name <name>
./scripts/manage.sh remove <id> [--force]
./scripts/manage.sh list [--status]
./scripts/manage.sh config <id>          # 编辑 OpenClaw 配置

# ─── 容器操作 ───
./scripts/manage.sh start <id|all>
./scripts/manage.sh stop <id|all>
./scripts/manage.sh restart <id|all>
./scripts/manage.sh logs <id> [--follow]
./scripts/manage.sh status <id>
./scripts/manage.sh shell <id>           # 进入容器 bash

# ─── 数据 ───
./scripts/manage.sh backup <id>

# ─── Make 快捷命令 ───
make list                               # 列出所有租户
make create                             # 交互式创建
make start-all / stop-all / restart-all
make backup-all
```

## 目录结构

```
openclaw-saas/
├── .env                        # 全局配置（API Key 等）
├── scripts/
│   ├── manage.sh               # 🔑 核心管理脚本
│   └── init-server.sh          # 服务器初始化
├── templates/                  # 租户配置模板
│   ├── docker-compose.tenant.yml
│   ├── openclaw.json
│   ├── SOUL.md / AGENTS.md / USER.md
├── admin/
│   ├── index.html              # Web 管理面板
│   └── nginx.conf
├── tenants/                    # 运行时生成
│   ├── acme-corp/
│   │   ├── .env                # 租户私有配置
│   │   ├── docker-compose.yml  # 容器定义
│   │   └── config/             # OpenClaw 配置
│   │       ├── openclaw.json
│   │       └── workspace/
│   │           ├── SOUL.md
│   │           ├── AGENTS.md
│   │           └── USER.md
│   └── another-tenant/
│       └── ...
└── backups/                    # 备份存储
```

## 飞书 Bot 创建指南

每个租户需要一个独立的飞书 Bot：

1. 打开 [飞书开放平台](https://open.feishu.cn/app)
2. 点击「创建企业自建应用」
3. 复制 **App ID** 和 **App Secret**
4. 在「权限管理」中添加以下权限：
   - `im:message` (消息读写)
   - `im:message:send_as_bot` (以 Bot 身份发消息)
   - `im:chat.members:bot_access`
5. 在「应用能力」中启用「机器人」
6. 在「事件订阅」中：
   - 选择「使用长连接接收事件」(WebSocket)
   - 添加事件 `im.message.receive_v1`
7. 发布应用并等待审核

## 自定义 AI 人设

每个租户的 AI 助手可以有不同的人设。编辑 SOUL.md：

```bash
./scripts/manage.sh config <tenant_id>
# 或直接编辑文件：
vi tenants/<tenant_id>/config/workspace/SOUL.md
```

修改后重启租户生效：

```bash
./scripts/manage.sh restart <tenant_id>
```

## 资源估算

| 规模 | 内存 | CPU | 推荐服务器 |
|------|------|-----|-----------|
| 5 租户 | ~2 GB | 2 核 | 2C4G |
| 10 租户 | ~4 GB | 4 核 | 4C8G |
| 30 租户 | ~12 GB | 8 核 | 8C16G |

## 常见问题

**Q: 容器启动失败怎么办？**
```bash
./scripts/manage.sh logs <tenant_id>  # 查看日志
```

**Q: 如何修改模型？**
编辑 `tenants/<id>/config/openclaw.json` 中的 `agents.defaults.model.primary`，然后重启。

**Q: 如何更换飞书 Bot？**
编辑 `tenants/<id>/.env` 中的 `FEISHU_APP_ID` 和 `FEISHU_APP_SECRET`，同时更新 `config/openclaw.json`，然后重启。

**Q: 删除的租户能恢复吗？**
可以。`remove` 命令会将数据移到 `.trash/` 目录，手动移回 `tenants/` 即可。

**Q: 如何接入 Telegram 而不是飞书？**
修改 `templates/openclaw.json`，将 `channels.feishu` 替换为 `channels.telegram` 配置。参考 [OpenClaw Telegram 文档](https://docs.openclaw.ai/channels/telegram)。

## License

MIT
