.PHONY: init create list start-all stop-all restart-all backup-all clean help

MANAGE = ./scripts/manage.sh

# ─── 初始化 ───
init:
	@bash ./scripts/init-server.sh

# ─── 创建租户（交互式） ───
create:
	@echo "🆕 创建新租户"
	@echo ""
	@read -p "  租户 ID: " tid; \
	read -p "  飞书 App ID: " fid; \
	read -p "  飞书 App Secret: " fsec; \
	read -p "  Bot 名称 (默认: AI助手): " bname; \
	bname=$${bname:-AI助手}; \
	$(MANAGE) create "$$tid" --feishu-app-id "$$fid" --feishu-app-secret "$$fsec" --bot-name "$$bname"

# ─── 列出租户 ───
list:
	@$(MANAGE) list --status

# ─── 批量操作 ───
start-all:
	@$(MANAGE) start all

stop-all:
	@$(MANAGE) stop all

restart-all:
	@$(MANAGE) restart all

# ─── 备份所有租户 ───
backup-all:
	@echo "📦 备份所有租户..."
	@for dir in tenants/*/; do \
		tid=$$(basename "$$dir"); \
		if [ -f "$$dir/.env" ]; then \
			$(MANAGE) backup "$$tid"; \
		fi; \
	done
	@echo "✅ 全部备份完成"

# ─── 清理 ───
clean:
	@echo "🧹 清理 .trash 目录..."
	@rm -rf .trash
	@echo "✅ 清理完成"

# ─── 帮助 ───
help:
	@$(MANAGE) help
