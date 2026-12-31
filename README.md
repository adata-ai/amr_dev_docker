# 開發用 container

ROS 2 Humble 的 container（Ubuntu 22.04、arm64），用來在 AMR 的 MIC-732 上編譯與執行 [micro_ros](https://github.com/adata-ai/micro_ros)、[realsense-ros](https://github.com/adata-ai/realsense-ros)、[sllidar_ros2](https://github.com/adata-ai/sllidar_ros2) 和 [amr_description](https://github.com/adata-ai/amr_description)。

第一次使用請看[操作文件](docs/MIC732_AMR_開發版操作文件.md)，它從檢查主機開始，一步一步帶到所有感測器都有資料。本 README 說明 container 本身的細節和維護方式。

## 已驗證環境

| 項目 | 版本 |
|---|---|
| 主機 | 研華 MIC-732（arm64） |
| BSP | JetPack 6.2（L4T 36.4.3，kernel `5.15.148-tegra`） |
| 主機 kernel patch | `uvcvideo` `1.1.1-realsense` |
| 主機 Docker | 29.1.3 |
| container 系統 | Ubuntu 22.04 |
| container ROS 2 | Humble |
| container librealsense | v2.58.3，V4L2 後端 |

以上是我們實際編譯、執行並確認過 topic 的環境，驗證日期為 2026-12-29。文件內容以這個環境的實測結果為準；其他硬體、BSP、ROS 2 版本或參數組合沒有驗證過，使用前請自行測試。

> **安全：** 對 `/cmd_vel` 發送速度指令時，車子會真的移動。本文件不會發送這個指令。操作期間請把車停在平坦的地方，急停按鈕放在手邊。

主機需要 Docker、RealSense 的 kernel patch 和 udev 規則，以及連接 LiDAR 的網路設定，開發版 AMR 交付時都已經準備好（見第 1 步）。ROS 2 和其他相依套件都在 container 裡。

## Image 內容

- Ubuntu 22.04 上的 ROS 2 Humble desktop（含 RViz）
- librealsense **v2.58.3**，從原始碼編譯，使用 V4L2 後端、不開 CUDA。相機透過主機的 kernel 驅動存取，所以主機的 kernel 要打 RealSense patch。
- 四個 repo 的相依套件，build 時用 rosdep 安裝。每個 repo 都鎖在 Dockerfile 指定的 release tag，所以同一版 image 的相依套件固定不變；鎖定的版本記在 image 裡的 `/etc/amr_ros2_dev/versions`。repo 本身不在 image 裡，而是放在你的 workspace，執行時掛載進 container。

| 檔案 | 用途 |
|---|---|
| `dockerfile/dockerfile_amr_dev_arm64` | Image 的定義 |
| `scripts/build.sh` | 建立 image `amr_ros2_dev:<TAG>`，TAG 預設 `humble` |
| `scripts/ci/`、`.github/workflows/` | 自動建置、測試和發布 image，見 [CI/CD 說明](docs/ci-cd.md) |

## 1. 準備主機

開發版 AMR 交付時，**主機環境已經裝好**。在**主機上**依序執行下面各項檢查，結果都正確就直接到[專案目錄](#專案目錄)，不用安裝任何東西。標示「（選做）」的步驟，只有重刷 BSP 或換主機後，檢查結果不對時才需要做。

### BSP 與 Docker

```bash
cat /etc/nv_tegra_release
docker --version
docker ps
```

- 第一行顯示 `R36`、`REVISION: 4.3`，也就是 JetPack 6.2。
- `docker ps` 不加 `sudo` 也能執行，沒有出現 `permission denied`。

需要重新安裝 Docker 時，見[官方說明](https://docs.docker.com/engine/install/ubuntu/)。

### RealSense kernel patch

```bash
modinfo -F version uvcvideo
```

- 顯示 `1.1.1-realsense`：已經裝好，**不用再做**。
- 沒有 `-realsense`：還沒裝。相機仍然偵測得到，但 IMU 和影像的 metadata 可能讀不到，要照下面的步驟安裝。

<details>
<summary>（選做）展開安裝步驟</summary>

先確認平台，以下步驟適用 JetPack 6.2（L4T 36.4.3）：

```bash
uname -r                    # expect 5.15.148-tegra
cat /etc/nv_tegra_release   # expect R36 (release), REVISION: 4.3
```

拔掉所有 RealSense 相機，再執行：

```bash
sudo apt-get update
sudo apt-get install -y build-essential git libssl-dev curl v4l-utils
git clone --depth 1 -b v2.58.3 https://github.com/realsenseai/librealsense.git ~/librealsense
cd ~/librealsense
sudo ./scripts/patch-realsense-ubuntu-L4T.sh
```

- 需要連網下載 kernel 原始碼，並保留約 2.5 GB 的可用空間，過程約 30–45 分鐘。
- 出現 `Remove all RealSense cameras attached` 時，確認相機都拔掉了，再按任意鍵。出現 NVIDIA 原始碼授權的提示時，要在 30 秒內按任意鍵接受。
- 最後出現 `Module videodev is in use` 和 `Failed to unload module videodev` 是正常的，重開機後才會載入新的模組。

執行完後重開機：

```bash
sudo reboot
```

重開機後再執行一次 `modinfo -F version uvcvideo`，確認顯示 `1.1.1-realsense`。接著鎖住 kernel 套件，否則之後 `apt upgrade` 升級 kernel，patch 會失效，而且不會有錯誤訊息：

```bash
sudo apt-mark hold nvidia-l4t-kernel nvidia-l4t-kernel-dtbs \
    nvidia-l4t-kernel-headers nvidia-l4t-kernel-oot-headers \
    nvidia-l4t-kernel-oot-modules
```

</details>

### RealSense udev 規則

```bash
ls /etc/udev/rules.d/ | grep realsense
```

- 有 `99-realsense-libusb.rules`：已經裝好，**不用再做**。
- 沒有：要照下面的步驟安裝。udev 由主機管理，在 container 裡安裝沒有作用。

<details>
<summary>（選做）展開安裝步驟</summary>

照 librealsense [安裝說明](https://github.com/realsenseai/librealsense/blob/v2.58.3/doc/installation.md)裡設定 udev 規則的步驟（`setup_udev_rules.sh`），在主機上安裝。

</details>

### LiDAR 網路設定

LiDAR 走有線網路，IP 是 `10.32.60.11`（前）和 `10.32.60.12`（後）。

```bash
ip -br addr
ping -c 3 10.32.60.11
ping -c 3 10.32.60.12
```

- 主機有 `10.32.60.10`，而且兩顆 LiDAR 都 ping 得到：已經設定好，**不用再做**。
- 主機沒有 `10.32.60.10`：要照下面的步驟設定。
- 主機有 `10.32.60.10`，但 ping 不到 LiDAR：確認 LiDAR 有上電，網路線有接好。

<details>
<summary>（選做）展開設定步驟</summary>

在主機的網路設定裡，把連接 LiDAR 的有線網路改成手動 IPv4：位址 `10.32.60.10`，遮罩 `255.255.255.0`。設定後再執行一次上面的檢查。

</details>

### 專案目錄

`~/amr_dev` 是本專案的目錄名稱。本文件的原始碼、編譯和 container 掛載路徑都以這個目錄為基準。

本文件會用到的名稱：

| 名稱 | 是什麼 |
|---|---|
| `~/amr_dev` | 主機上的專案目錄，掛載到 container 裡的 `/home/amr/amr_dev` |
| `amr_ros2_dev:humble` | `build.sh` 建立的 image |
| `amr_ros2_dev` | 用這個 image 啟動的 container |

在**主機上**準備下列結構，之後整個 `~/amr_dev` 會掛載進 container：

```
~/amr_dev
├── docker        <- this folder
│   ├── dockerfile
│   └── scripts
└── ros2_ws
    └── src       <- cloned repositories
```

```bash
mkdir -p ~/amr_dev/ros2_ws/src
cd ~/amr_dev/ros2_ws/src
git clone -b main https://github.com/adata-ai/micro_ros.git
git clone -b main https://github.com/adata-ai/realsense-ros.git
git clone -b main https://github.com/adata-ai/sllidar_ros2.git
git clone -b main https://github.com/adata-ai/amr_description.git
```

再 clone 本 repo。指令最後的路徑會把資料夾改名成 `docker`，**不要省略**，後面的步驟都用這個名稱：

```bash
git clone -b main https://github.com/adata-ai/amr_dev_docker.git ~/amr_dev/docker
```

## 2. 建立 image

有兩種方式，擇一即可。兩種最後都會得到 `amr_ros2_dev:humble`，後面的步驟完全相同。先在**主機上**查自己的 UID 和 GID：

```bash
id -u; id -g
```

### 方式 A：下載已建好的 image

適用於上面兩個數字依序是 **`1000` 和 `1001`** 的時候，MIC-732 的主機使用者都是這樣。

已建好的 image 是 `adatarobot/amr_ros2_dev:latest`，也就是目前發布的正式版，裡面的使用者 `amr` 固定是 UID 1000、GID 1001，和在 MIC-732 上用方式 B 建出來的一樣。下載約 5 GB，不用自己編譯：

```bash
docker pull adatarobot/amr_ros2_dev:latest
docker tag adatarobot/amr_ros2_dev:latest amr_ros2_dev:humble
```

查看下載的是哪一版：

```bash
docker image inspect -f '{{ index .Config.Labels "org.opencontainers.image.version" }}' amr_ros2_dev:humble
```

### 方式 B：自己建 image

UID 不是 `1000` 或 GID 不是 `1001` 時請用這個方式，否則 workspace 裡的檔案會屬於別的使用者或群組。想自己修改 image 時也用這個方式。

請直接在要使用的 MIC-732 上建 image。過程需要連網，約需 20～40 分鐘，依網路速度而定，完成後的 image 約 5 GB。

在**主機上**用一般使用者執行，**不要加 `sudo`**，因為 script 會把目前使用者的 UID 和 GID 帶進 image：

```bash
cd ~/amr_dev
bash docker/scripts/build.sh
```

最後出現 `Image 'amr_ros2_dev:humble' built.` 就是成功。

## 3. 啟動 container

只需要執行一次。在**主機上**執行：

```bash
docker run -dit --name amr_ros2_dev \
  --privileged --network host --ipc host \
  -e DISPLAY=${DISPLAY:-:0} \
  -e ROS_DOMAIN_ID=99 \
  -e ROS_WS=/home/amr/amr_dev/ros2_ws \
  -v /tmp/.X11-unix:/tmp/.X11-unix \
  -v /dev:/dev \
  -v /etc/udev:/etc/udev:ro \
  -v /etc/localtime:/etc/localtime:ro \
  -v ~/amr_dev:/home/amr/amr_dev \
  -w /home/amr/amr_dev/ros2_ws \
  amr_ros2_dev:humble bash
```

之後每開一個終端機，都用這個指令進入同一個 container：

```bash
docker exec -it -u amr amr_ros2_dev bash
```

第一次進入後，先在 container 裡看有沒有其他 topic：

```bash
ros2 topic list
```

這時應該**只有** `/parameter_events` 和 `/rosout`。出現其他 topic 時先不要往下做，代表有別的程式也在用同一個 domain，雙方會互相收到 topic，包括讓車子移動的 `/cmd_vel`。來源可能是：

- **這台主機上的其他 container**：在主機上用 `docker ps` 查看，再用 `docker stop <container_name>` 停掉。
- **同一個網路上的別台車或電腦**：先關掉對方，或把主機移到另一個網路。

關於這個 container：

- 進入後會在 `~/amr_dev/ros2_ws`，ROS 2 已經 source 好。
- `ROS_DOMAIN_ID` 要和 CCU 韌體的設定相同，才看得到 CCU 的 topic，目前確認過的車都是 99。
- container 以 privileged 模式執行，並使用主機的 `/dev` 和網路，所以存取得到 CCU 序列埠、相機和 LiDAR。
- container 裡的使用者是 `amr`，不是 root，但有 `sudo` 權限。UID 和 GID 與建 image 的主機使用者相同，所以 workspace 裡的檔案仍屬於你。需要安裝套件時，container 裡可以直接用 `sudo`，不用密碼。

| 要做什麼 | 主機上執行 |
|---|---|
| 停止 | `docker stop amr_ros2_dev` |
| 重開機或停止後，再啟動 | `docker start amr_ros2_dev` |

- `exit` 只會離開 container，不會停掉它。離開或關掉視窗前，先按 Ctrl-C 停掉執行中的程式，否則它會留在 container 裡繼續執行；這時可以用 `docker restart amr_ros2_dev` 清掉。
- 重開機後 container 不會自動啟動，執行 `docker start` 就好，不用重新執行 `docker run`，也不用重新編譯。
- 要移除 container 或重建 image 時，見[維護](#維護)。

## 4. 編譯 workspace

在 container 裡執行：

```bash
colcon build --symlink-install
source install/setup.bash
```

在 MIC-732 上約需 2 分半鐘，最後應該是 `Summary: 9 packages finished`，沒有 `failed` 或 `aborted`。出現 `packages had stderr output` 是編譯警告，不影響使用。

`install/setup.bash` 存在之後，新開的 shell 會自動 source。

## 5. 啟動各驅動

container 和 workspace 到這裡就準備好了，原始碼和編譯都不用再做一次。接下來依各 repo 的 README，**從「執行」一節開始**設定、啟動和確認：

| Repo | 裝置 |
|---|---|
| [micro_ros](https://github.com/adata-ai/micro_ros) | CCU |
| [sllidar_ros2](https://github.com/adata-ai/sllidar_ros2) | 前、後 LiDAR |
| [realsense-ros](https://github.com/adata-ai/realsense-ros) | 前、後深度相機 |
| [amr_description](https://github.com/adata-ai/amr_description) | 車體模型和感測器位置，用來在 RViz 同時看所有感測器 |

每個 repo 各用一個終端機，都在 container 裡執行。CCU、LiDAR 和相機一次都只能給一個程式使用，啟動前先在**主機上**用 `docker ps` 查看，會用到同樣裝置的其他 container 要先用 `docker stop <container_name>` 停掉。重開機後也要再確認一次。

## 維護

第一次安裝不需要這一節。依情況決定要做哪一項：

| 情況 | 要做什麼 |
|---|---|
| 只改 `rs_camera.yaml` | 重新 launch 就好 |
| 改了程式、用 `git pull` 更新，或加入新的 repo | 重新執行[第 4 步](#4-編譯-workspace) |
| 本 repo 有更新，或 image 被刪除、損壞 | [重建 image](#重建-image) |

### 移除 container 之前先備份

重建 image 時要先移除 container。**移除 container 會清掉只存在裡面的所有改動，而且無法復原。**

| | 內容 |
|---|---|
| 會消失 | 自己安裝的套件（例如用 `apt` 裝的），以及 `~/amr_dev` 以外的檔案 |
| 不會消失 | `~/amr_dev` 裡的原始碼、設定檔和編譯結果，它們存放在主機上 |

要保留的檔案，先在 container 裡複製到 `~/amr_dev`。自己安裝的套件要在新的 container 裡重新安裝。

停止、重新啟動 container 和主機重開機，都不會清掉這些改動。

### 重建 image

在**主機上**移除舊的 container，再重新執行第 2 到第 4 步。container 不移除的話，仍會使用舊的 image：

```bash
docker rm -f amr_ros2_dev
```

用方式 A 時，重新 `docker pull` 和 `docker tag` 就會換成目前發布的正式版。用方式 B 時，執行 `build.sh` 會問要不要先刪除舊的 image，按 `y` 刪除，按 `n` 保留。

## 疑難排解

| 症狀 | 處理方式 |
|---|---|
| 執行 `docker` 出現 `permission denied` | 使用者不在 `docker` 群組。在主機上執行 `sudo usermod -aG docker $USER`，登出再登入。不要改用 `sudo` 執行 `build.sh` |
| 裝置被占用 | 可能是之前沒按 Ctrl-C 就關掉視窗，程式還在執行。在主機上執行 `docker restart amr_ros2_dev`，再重新進入 container。仍然不行時，用 `docker ps` 檢查其他 container |
| 開不了 RViz 等視窗 | 確認主機已經登入桌面，而且登入的使用者和建立 image 的使用者相同。換過螢幕或遠端桌面時，在主機的桌面終端機執行 `echo $DISPLAY`，再到 container 裡執行 `export DISPLAY=<display>`，換成查到的值 |

## 已知限制

- 只驗證過在 MIC-732 上建立和執行這個 image。
- container 以 privileged 模式執行，並直接使用主機的網路和 `/dev`，權限很大。請只在受信任的網路和主機上使用。
- container 使用的是主機的 kernel，所以 kernel patch 一定要裝在主機上，image 沒辦法代替。

## 授權

各驅動的授權條款見各自的 repo。

本 repo 的 Dockerfile 和 script 以「現狀」提供，不附帶任何擔保。用在實際的機器人上之前，請自行評估並測試安全性。
