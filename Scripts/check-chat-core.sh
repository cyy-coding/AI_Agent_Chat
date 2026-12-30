#!/bin/bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
check_directory="$(mktemp -d "${TMPDIR:-/tmp}/chat-core.XXXXXX")"
trap 'rm -rf "$check_directory"' EXIT
cd "$repo_root"

xcrun swiftc -swift-version 5 -default-isolation MainActor -parse-as-library \
    -module-cache-path "$check_directory/cache" \
    AI_Agent_Chat/Chat/Models/ChatModels.swift \
    AI_Agent_Chat/Chat/Models/ChatDemoCase.swift \
    AI_Agent_Chat/Chat/Presentation/ChatState.swift \
    AI_Agent_Chat/Chat/Transport/ChatTransport.swift \
    AI_Agent_Chat/Chat/Transport/ChatDemoContent.swift \
    AI_Agent_Chat/Chat/Streaming/TextRevealScheduler.swift \
    AI_Agent_Chat/Chat/Persistence/ChatHistoryStore.swift \
    AI_Agent_Chat/Chat/Session/ChatSession.swift \
    Tests/ChatCoreChecks.swift -o "$check_directory/checks"
"$check_directory/checks"
