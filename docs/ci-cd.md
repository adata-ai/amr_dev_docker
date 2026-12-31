# CI/CD 說明

本文件寫給維護本 repo 的人：image 怎麼自動建置、測試和發布，第一次要怎麼設定，以及發版和回滾的步驟。只想使用 image 的話，看 [README](../README.md) 就夠了。

## 流程

```mermaid
flowchart TD
    A["工作分支 → PR 到 dev<br/>（不跑 CI）"] --> B["PR dev → main"]
    B --> C{"CI：build-and-test<br/>約 15–60 分鐘"}
    C -- 失敗 --> B
    C -- 通過 + review --> D["merge 到 main"]
    D --> E["在 main 打 tag vX.Y.Z"]
    E --> F["CD：建置、只用 digest 推送<br/>拉回同一個 digest 測試<br/>通過才標成 adatarobotrd/amr_ros2_dev:vX.Y.Z-rc（private）<br/>建立 Release 草稿"]
    F --> G["實車測試"]
    G -- 沒通過 --> H["不發布；修好後打下一個 tag"]
    G -- 通過 --> I["按 Publish release"]
    I --> J["Promote：檢查版本<br/>複製同一個 digest 到 adatarobot/amr_ros2_dev:latest（public）"]
```

| Workflow | 什麼時候跑 | 做什麼 | 推到哪裡 |
|---|---|---|---|
| `ci.yml` | PR 到 `main` | 靜態檢查、建 image、在 image 裡測試 | 不推 |
| `cd.yml` | 在 `main` 上推 tag `vX.Y.Z` | 同上，加上弱點掃描。image 先只用 digest 推上去，再把**同一個 digest** 拉回來測試，通過才標上 `-rc`，所以測的和發布的一定是同一個 image；最後建立 Release 草稿 | `adatarobotrd/amr_ros2_dev:vX.Y.Z-rc` |
| `promote.yml` | 發布 Release；或手動執行 | 檢查版本，把 `-rc` 原樣複製成 `latest` | `adatarobot/amr_ros2_dev:latest` |

所有 job 都跑在 GitHub 提供的 runner（CI、CD 用 arm64 的 `ubuntu-24.04-arm`），public repo 免費。不用公司的 self-hosted runner：public repo 的 PR 可能來自外部，不能讓它在我們的機器上執行。

## CI 檢查什麼

| 層 | 內容 | 腳本 |
|---|---|---|
| 靜態檢查 | hadolint（Dockerfile）、shellcheck（腳本）、actionlint（workflow） | `scripts/ci/lint.sh` |
| 版本一致 | Dockerfile 的 librealsense 和 realsense-ros 要求的版本，major.minor 要相同。這兩個版本不一致時編譯不會報錯，到相機啟動時才出問題 | `scripts/ci/check_versions.sh` |
| image 結構 | 使用者 `amr` 是 1000:1001（和 MIC-732 的主機使用者相同）、在 `sudo`、`dialout`、`video`、`plugdev` 群組；`sudo` 不用密碼；librealsense 版本正確，而且 apt 沒有另外裝一份；`rosdep check` 沒有缺少的相依套件；image 超過 7 GB 時警告 | `scripts/ci/image_test.sh`、`scripts/ci/test_image.sh` |
| 功能 | 用 `amr` 在 image 裡 clone 鎖定版本的四個 repo 並 `colcon build`；`realsense2_camera` 連到自己編的 librealsense；三個驅動的執行檔都在；`amr_description` 的 `all`、`nurse` 兩種車型都能在沒有 RViz 的情況下發布模型，而且兩者不同 | `scripts/ci/image_test.sh` |
| 只在 CD | Trivy 弱點掃描（只報告、不擋）；SBOM 和 provenance 隨 image 發布；推送前後都確認 `adatarobotrd/amr_ros2_dev` 不能被匿名讀取 | `cd.yml` |

需要硬體的部分（相機、光達、CCU、RViz 畫面）CI 做不到，留給實車測試。

在自己的電腦上也可以跑（需要 Docker）。image 測試要求使用者是 1000:1001，所以用 `build.sh` 建的 image 只有在你的 UID 是 1000、GID 是 1001 時才會通過；其他情況請另外建一個測試用的 image：

```bash
scripts/ci/lint.sh
scripts/ci/check_versions.sh
docker build -t amr_ros2_dev:citest -f dockerfile/dockerfile_amr_dev_arm64 .
scripts/ci/test_image.sh amr_ros2_dev:citest
```

Dockerfile 沒有 arm64 專用的內容，在 x86 電腦上也能用同樣的指令建出 amd64 版來測腳本；正式的 image 只發布 arm64。

## 第一次設定

以下只需要做一次，要有 repo 的 Admin 權限和兩個 Docker Hub 帳號的登入權限。

### 1. Docker Hub repository

在 Docker Hub 上建立（**Repositories → Create a repository**）：

| 帳號 | Repository | 可見度 |
|---|---|---|
| `adatarobotrd` | `amr_ros2_dev` | **Private**：放尚未實車測試的 `-rc` 和建置 cache |
| `adatarobot` | `amr_ros2_dev` | **Public**：只放 `latest` |

沒有先建立的話，第一次推送時 Docker Hub 會用帳號的預設可見度自動建立。CD 推完 `-rc` 後會檢查它不能被匿名讀取，萬一是 public 就會失敗。

### 2. Docker Hub token

分別登入兩個帳號，在 **Account settings → Personal access tokens → Generate new token** 產生 token：

| 用途 | 帳號 | 權限 |
|---|---|---|
| CD 推 `-rc` 和 cache | `adatarobotrd` | Read & Write |
| Promote 讀 `-rc` | `adatarobotrd` | Read-only（也可以共用上一個） |
| Promote 推 `latest` | `adatarobot` | Read & Write |

token 只會顯示一次，產生後直接貼到下一步，不要存在別的地方。org 現有的 `DOCKERHUB_*` secrets 只開放給 private repo，本 repo 讀不到，所以要另外設。

### 3. GitHub environment

token 放在 environment 裡，並限定只有 release tag 能用，PR（包括 fork 來的 PR）完全碰不到。

到 repo 的 **Settings → Environments → New environment**，建立兩個：

**`dockerhub-rc`**（給 `cd.yml`）

1. **Deployment branches and tags** 選 **Selected branches and tags**，按 **Add deployment branch or tag rule**，Ref type 選 **Tag**，pattern 填 `v*`。
2. **Environment secrets → Add environment secret**：
   - `DOCKERHUB_RD_TOKEN`：adatarobotrd 的 Read & Write token。

**`dockerhub-release`**（給 `promote.yml`）

1. **Deployment branches and tags** 選 **Selected branches and tags**，加兩條規則：
   - Ref type **Tag**，pattern `v*`：發布 Release 時用。
   - Ref type **Branch**，pattern `main`：手動執行 Promote 時用。
2. **Environment secrets**：
   - `DOCKERHUB_RD_TOKEN`：adatarobotrd 的 token（Read-only 即可）。
   - `DOCKERHUB_RELEASE_TOKEN`：adatarobot 的 Read & Write token。
3. **Required reviewers** 不用勾：按下 Publish release 的人就是核准的人。

### 4. main 的 ruleset

讓 main 只能經由 PR、而且 CI 通過才能 merge。

到 **Settings → Rules → Rulesets → New ruleset → New branch ruleset**：

1. **Ruleset name**：`main`；**Enforcement status**：**Active**。
2. **Target branches → Add target → Include default branch**。
3. 勾選以下規則：
   - **Restrict deletions**
   - **Block force pushes**
   - **Require a pull request before merging**：**Required approvals** 依團隊習慣，填 0 或 1。
   - **Require status checks to pass**：按 **Add checks**，輸入 `build-and-test`，來源選 **GitHub Actions**。清單裡找不到的話，先讓一個 PR 到 main 跑過一次 CI，再回來加。
4. **Bypass list** 保持空白；緊急時才加 **Repository admin** 並選 **For pull requests only**。
5. 按 **Create**。

### 5. tag 的 ruleset（必要）

這一步**一定要做**，它才是真正保護兩個 environment 的關卡。推 tag 時，GitHub 跑的是**那個 tag 指到的 commit 裡的** workflow 檔；發布 Release 時也一樣。如果任何有寫入權限的人都能打 `v*` tag，就能在自己的分支改掉 workflow 裡的檢查，再打個 tag 拿到 Docker Hub token。`check_tag.sh` 只能防止不小心，防不了故意。

限制只有維護者能建立 `v*` tag，也不能移動或刪除已打的 tag：

**New ruleset → New tag ruleset**：名稱 `release-tags`，Active；**Target tags → Add target → Include by pattern** 填 `v*`；勾 **Restrict creations**、**Restrict updates**、**Restrict deletions**；**Bypass list** 加 **Maintain** 和 **Repository admin** 角色。

### 6. Actions 設定（建議）

**Settings → Actions → General**：

- **Fork pull request workflows from outside collaborators** 選 **Require approval for all external contributors**：外部 PR 要有人看過才會開始跑 CI。
- **Workflow permissions** 維持 **Read repository contents and packages permissions** 即可，需要寫入的 job 已經在 workflow 裡個別宣告。

## 發版

1. 開 PR 從 `dev` 到 `main`，等 `build-and-test` 通過、review 完成後 merge。
2. 在 main 上打 tag。版本號規則照 commit_rules：

   ```bash
   git switch main && git pull
   git tag vX.Y.Z
   git push origin vX.Y.Z
   ```

3. CD 約 20–60 分鐘。完成後：
   - `adatarobotrd/amr_ros2_dev:vX.Y.Z-rc` 已經推上去。
   - **Releases** 頁面多了一個 `vX.Y.Z` 草稿，裡面有 `-rc` 的 digest 和實車測試清單。
4. 在 MIC-732 上測試：

   ```bash
   docker login -u adatarobotrd
   docker pull adatarobotrd/amr_ros2_dev:vX.Y.Z-rc
   docker tag adatarobotrd/amr_ros2_dev:vX.Y.Z-rc amr_ros2_dev:humble
   ```

   之後照 README 第 3 步以後，或照操作文件的實車檢查做。
5. 全部通過後，打開草稿，按 **Publish release**（不要勾 **Set as a pre-release**）。Promote 會自動：
   - 確認 `-rc` 存在，而且標記的版本就是這個 tag；
   - 確認它比目前的 `latest` 新；
   - 用 skopeo 把同一個 digest 複製成 `adatarobot/amr_ros2_dev:latest`，並在 Release 說明裡補上結果。

實車沒通過時，**不要發布**，草稿留著或刪掉都可以。修好後走一次新的 PR，打下一個版本的 tag，例如 `v1.2.1`。不要移動或重用已經打過的 tag。

CD 中途失敗時（例如 Docker Hub 暫時連不上），可以在 Actions 頁面按 **Re-run failed jobs**：`-rc` 只有在測試通過後才會標上，所以如果同一個 commit 的 `-rc` 已經存在，重跑時會跳過建置，直接做剩下的步驟。`-rc` 如果是**別的 commit** 建的，CD 會拒絕覆蓋，避免正在實車測試的 image 被換掉。

## 回滾

`latest` 有問題時，把上一個好的版本再 promote 一次：

1. **Actions → Promote → Run workflow**，Use workflow from 選 `main`。
2. **tag** 填要回去的版本，例如 `v1.1.0`，勾 **rollback**，按 **Run workflow**。

不勾 rollback 時，Promote 會拒絕把 `latest` 換成比較舊的版本，以免誤操作。同一個畫面也可以用來重試失敗的 Promote，例如 Docker Hub 暫時連不上時。這種情況不用勾 rollback。

## 常見維護

| 要做什麼 | 怎麼做 |
|---|---|
| 換相依 repo 的版本 | 改 Dockerfile 的 `MICRO_ROS_REF`、`REALSENSE_ROS_REF`、`SLLIDAR_ROS2_REF`、`AMR_DESCRIPTION_REF`，走 PR。CI 會用新版本建置並編譯 |
| 換 librealsense 版本 | 改 `LIBREALSENSE_VERSION`。major.minor 要和 realsense-ros 的 `find_package(realsense2 X.Y.Z)` 相同，否則 CI 會失敗 |
| 更新 action 或工具版本 | workflow 裡的 action 必須寫完整 commit SHA（repo 設定要求）；`lint.sh` 和 `cd.yml` 裡的工具 image 也用 digest 固定。更新時一起改後面的版本註解 |

## 執行時間

GitHub 提供的 arm64 runner 只有 4 核心，比 MIC-732 慢。

| 情況 | 大約時間 |
|---|---|
| 沒有 cache（第一次，或改了 Dockerfile 前段） | 45–60 分鐘 |
| 同一個 PR 再推一次 | 15–20 分鐘 |
| CD（用上一次 CD 留下的 cache） | 20–30 分鐘 |

每個 PR 的第一次 CI 通常沒有 cache：GitHub 的 cache 只能在同一個 PR 內，或從 main 的 push 取得，而本 repo 不在 main 的 push 上跑 CI。CD 的 cache 放在 private 的 `adatarobotrd/amr_ros2_dev:buildcache`，每次發版都能沿用。
