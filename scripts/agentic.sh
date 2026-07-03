#!/bin/bash
# agentic.sh
# claude-agent LXC でのエージェント起動エントリポイント
#
# 使用例:
#   ./scripts/agentic.sh          # tmux セッション内で claude を起動
#   ./scripts/agentic.sh attach   # 既存 tmux セッションにアタッチ

set -euo pipefail

SESSION_NAME="claude"
WORKSPACE="/home/agent/workspace"

case "${1:-start}" in
    start)
        # tmux セッションが存在しなければ作成
        if ! tmux has-session -t "$SESSION_NAME" 2>/dev/null; then
            echo "Creating tmux session '$SESSION_NAME'..."
            tmux new-session -d -s "$SESSION_NAME" -c "$WORKSPACE"
            # 環境変数読み込み
            tmux send-keys -t "$SESSION_NAME" "export KUBECONFIG=/home/agent/.kube/config" Enter
            # claude 起動
            tmux send-keys -t "$SESSION_NAME" "claude --dangerously-skip-permissions" Enter
            echo "Session '$SESSION_NAME' started."
        else
            echo "Session '$SESSION_NAME' already exists."
        fi
        tmux attach -t "$SESSION_NAME"
        ;;
    attach)
        tmux attach -t "$SESSION_NAME"
        ;;
    status)
        tmux list-sessions 2>/dev/null || echo "No tmux sessions running"
        ;;
    stop)
        tmux kill-session -t "$SESSION_NAME" 2>/dev/null || echo "Session not found"
        ;;
    *)
        echo "Usage: $0 [start|attach|status|stop]"
        exit 1
        ;;
esac
