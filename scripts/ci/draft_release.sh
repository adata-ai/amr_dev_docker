#!/bin/bash
# Creates the draft GitHub Release for a tag after its -rc image is pushed. The
# tester publishes the draft after the field test, which starts promote.yml.
# Usage: scripts/ci/draft_release.sh <tag> <rc image> <digest>   (needs GH_TOKEN)
set -euo pipefail

TAG="${1:?usage: draft_release.sh <tag> <rc image> <digest>}"
RC_IMAGE="${2:?usage: draft_release.sh <tag> <rc image> <digest>}"
DIGEST="${3:?usage: draft_release.sh <tag> <rc image> <digest>}"

if gh release view "$TAG" > /dev/null 2>&1; then
    echo "::warning::A release for $TAG already exists; it was not changed. Check that it names $RC_IMAGE@$DIGEST."
    exit 0
fi

MANUAL_URL="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-adata-ai/amr_dev_docker}/blob/$TAG/docs/MIC732_AMR_開發版操作文件.md"
notes=$(mktemp)
cat > "$notes" << NOTES
## 測試用 image

\`\`\`
$RC_IMAGE
\`\`\`

digest：\`$DIGEST\`

## 實車測試

在 MIC-732 上登入 adatarobotrd 後 pull 上面的 image，依 [操作文件]($MANUAL_URL) 確認：

- [ ] container 能啟動，\`colcon build\` 全部成功
- [ ] CCU：micro_ros_agent 連上 \`/dev/ttyACM0\`，有 CCU 的 topic
- [ ] 兩顆光達都有 scan
- [ ] 每顆深度相機都有影像
- [ ] RViz 能和車體模型一起顯示

## 發布

全部通過後，按 **Publish release**（不要勾 pre-release）。系統會自動檢查版本，再把同一個 image 複製成 \`adatarobot/amr_ros2_dev:latest\`。

沒通過的話不要發布：修好後打下一個 tag。
NOTES

gh release create "$TAG" --draft --verify-tag --title "$TAG" --notes-file "$notes"
echo "Draft release for $TAG created."
