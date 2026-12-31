# MIC-732 AMR 開發版操作文件（ROS 2 Humble）

照著本文件，從一台 AMR 開始，把開發環境建起來，讓 CCU、兩顆光達、深度相機（`all` 兩顆、`nurse` 三顆）的資料出現在 ROS 2 topic 上，並在 RViz 和車體模型一起顯示。`all` 是完整的 AMR50 底盤，`nurse` 是 `all` 加上上層櫃體。

- 每一步最後都有「**確認**」，結果符合再往下做。
- 指令會標明在**主機上**或 **container 裡**執行。提示字元是 `amr@...` 時就是在 container 裡。
- 只有安裝 kernel patch（步驟 1-1）、建立 image（步驟 3）和編譯（步驟 5）比較花時間。

> **安全：** 對 `/cmd_vel` 發送速度指令時，車子會真的移動。本文件不會發送這個指令。操作期間請把車停在平坦的地方，急停按鈕放在手邊。

## 系統架構

三個驅動和車體模型都在 MIC-732 上的同一個 container 裡執行，container 直接使用主機的網路和 `/dev`。

| 裝置 | 連接方式 | 位置 | 驅動 |
|---|---|---|---|
| CCU（STM32 下位機） | USB 序列埠 | `/dev/ttyACM0` | [micro_ros](https://github.com/adata-ai/micro_ros) |
| 前光達 RPLIDAR S2E | 乙太網路 | `10.32.60.11` | [sllidar_ros2](https://github.com/adata-ai/sllidar_ros2) |
| 後光達 RPLIDAR S2E | 乙太網路 | `10.32.60.12` | [sllidar_ros2](https://github.com/adata-ai/sllidar_ros2) |
| 前、後相機 RealSense D435i，`nurse` 另有上層相機 | USB 3 | 用序號辨識 | [realsense-ros](https://github.com/adata-ai/realsense-ros) |
| 車體模型 | 不需要硬體 | 無 | [amr_description](https://github.com/adata-ai/amr_description) |

四顆超音波接在 CCU 上，資料由 CCU 發布。

本文件只說明操作步驟，各驅動的參數和細節請看各自的 README。container 的細節和維護方式見 [docker 的 README](../README.md)。

## 步驟 1：檢查主機

這一步都在**主機上**執行。

### 1-1 RealSense kernel patch

```bash
modinfo -F version uvcvideo
```

**確認：** 顯示 `1.1.1-realsense`。沒有 `-realsense` 就是還沒裝，照 [docker 的 README](../README.md) 的「RealSense kernel patch」安裝，約 30–45 分鐘，需要重開機。

### 1-2 RealSense udev 規則

```bash
ls /etc/udev/rules.d/ | grep realsense
```

**確認：** 有列出 `99-realsense-libusb.rules`。沒有時照 [docker 的 README](../README.md) 的「RealSense udev 規則」安裝。

### 1-3 停掉使用同樣感測器的程式

CCU 的序列埠、光達和相機，一次都只能給一個程式使用。先看有哪些 container 正在執行：

```bash
docker ps
```

有其他會啟動這些感測器的 container 時，先停掉：

```bash
docker stop <container_name>
```

也要關掉主機上的 `realsense-viewer`。

### 1-4 硬體

```bash
ls /dev/ttyACM*
ls /dev/video*
ping -c 3 10.32.60.11
ping -c 3 10.32.60.12
```

**確認：**

- 有 `/dev/ttyACM0`。
- 有列出 `/dev/video*`。完全沒有時，先關掉其他使用相機的程式，再重新插拔相機，仍然沒有就重開機。
- 兩顆光達都 ping 得到。ping 不到時，用 `ip -br addr` 確認主機有 `10.32.60.10` 這個 IP。

## 步驟 2：準備專案資料夾

在**主機上**執行：

```bash
mkdir -p ~/amr_dev/ros2_ws/src
cd ~/amr_dev/ros2_ws/src
git clone -b main https://github.com/adata-ai/micro_ros.git
git clone -b main https://github.com/adata-ai/realsense-ros.git
git clone -b main https://github.com/adata-ai/sllidar_ros2.git
git clone -b main https://github.com/adata-ai/amr_description.git
git clone -b main https://github.com/adata-ai/amr_dev_docker.git ~/amr_dev/docker
```

最後一行會把資料夾改名成 `docker`，路徑不要省略。

**確認：** 資料夾結構如下。

```bash
ls ~/amr_dev ~/amr_dev/ros2_ws/src
```

```
~/amr_dev
├── docker
│   ├── dockerfile
│   └── scripts
└── ros2_ws
    └── src
        ├── amr_description
        ├── micro_ros
        ├── realsense-ros
        └── sllidar_ros2
```

## 步驟 3：建立 image

在**主機上**執行，需要連網，不要加 `sudo`：

```bash
cd ~/amr_dev
bash docker/scripts/build.sh
```

在 MIC-732 上約需 20～40 分鐘，依網路速度而定。image 約 5 GB。

已經有同名的 image 時，script 會問要不要先刪除，按 `y` 刪除，按 `n` 保留。

主機使用者的 UID 是 1000、GID 是 1001 時（用 `id -u; id -g` 查看，MIC-732 都是這樣），也可以改成直接下載已建好的 image，不用等編譯，見 [README 的方式 A](../README.md#方式-a下載已建好的-image)。

**確認：** 最後出現 `Image 'amr_ros2_dev:humble' built.`。

## 步驟 4：啟動 container

只需要做一次。在**主機上**執行：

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

`ROS_DOMAIN_ID` 要和 CCU 韌體的設定相同，目前確認過的車是 99。

### 進入 container

之後每開一個視窗，都在**主機上**用同一個指令進入 container：

```bash
docker exec -it -u amr amr_ros2_dev bash
```

`exit` 只會離開，不會停掉 container。

**確認：** 在 container 裡執行，應該**只有** `/parameter_events` 和 `/rosout`：

```bash
ros2 topic list
```

出現其他 topic 時先不要往下做，代表同一個網路上有別台車或別的程式也在用 domain 99。這時雙方會互相看到 topic，包括讓車子移動的 `/cmd_vel`。請先關掉對方，或把主機移到另一個網路。

## 步驟 5：編譯

在 **container 裡**執行：

```bash
cd ~/amr_dev/ros2_ws
colcon build --symlink-install
source install/setup.bash
```

約需 2–3 分鐘。之後新開的視窗會自動 source。

**確認：** 最後是 `Summary: 9 packages finished`。出現 `packages had stderr output` 是正常的，沒有 `failed` 或 `aborted` 就好。

## 步驟 6：填入相機序號

### 6-1 查序號

在 **container 裡**執行：

```bash
rs-enumerate-devices -s
```

**確認：** `all` 車型列出兩顆 `RealSense D435I`（前、後），`nurse` 車型列出三顆（前、後、上層），韌體是 5.17.3.10 或更新。

### 6-2 分辨前、後、上層相機

清單看不出每顆裝在哪裡。先在**視窗 1** 啟動其中一顆，`<serial_number>` 換成其中一個序號，前面的 `_` 要保留：

```bash
ros2 launch realsense2_camera rs_launch.py serial_no:=_<serial_number>
```

在**視窗 2** 開 `rviz2`，按 **Add → By topic**，選 `/camera/camera/color/image_raw` 底下的 **Image**，用手輪流遮住車上每顆相機的鏡頭，畫面變暗的那一顆就是這個序號：

| 相機 | 位置 | 畫面 |
|---|---|---|
| 前相機 | 底盤前方 | 朝車前，視角貼近地面 |
| 後相機 | 底盤後方 | 朝車後 |
| 上層相機（只有 `nurse`） | 櫃體上方，離地約 1.3 m | 朝車前，視角較高 |

前相機和上層相機都朝車前，只看方向分不出來，一定要遮鏡頭確認。

記下序號和位置，關掉 RViz，在視窗 1 按 Ctrl-C，再換下一個序號。

### 6-3 寫進設定檔

在**主機上**編輯：

```bash
vim ~/amr_dev/ros2_ws/src/realsense-ros/realsense2_camera/config/rs_camera.yaml
```

- `<front_camera_serial_number>` 換成前相機的序號
- `<rear_camera_serial_number>` 換成後相機的序號
- `nurse` 車型：上層相機預設**不會啟動**，檔案最後的 `top_stereo_camera` 整段是註解。要啟動時，把 `- name: 'top_stereo_camera'` 到最後一行開頭的 `# ` 都刪掉（井字號和後面一個空格），讓 `- name` 和前兩顆對齊，再把 `<top_camera_serial_number>` 換成上層相機的序號。`all` 車型不用改這段

引號要保留。改完不用重新編譯，重新 launch 就生效。

光達不用設定，IP 已經寫在 `sllidar_ros2/config/lidar.yaml`（前 `10.32.60.11`、後 `10.32.60.12`）。

**確認：** 每顆相機的序號都填好，引號還在。`nurse` 的 `top_stereo_camera` 前面沒有 `#`：

```bash
grep -E "name:|serial_no:" ~/amr_dev/ros2_ws/src/realsense-ros/realsense2_camera/config/rs_camera.yaml
```

## 步驟 7：逐一測試

先一個一個測，出問題時比較容易找原因。每一項都是在**視窗 1** 啟動，在**視窗 2** 確認，做完在視窗 1 按 Ctrl-C 停掉，再測下一項。

### 7-1 CCU

視窗 1：

```bash
ros2 run micro_ros_agent micro_ros_agent serial --dev /dev/ttyACM0
```

**確認：** 視窗 1 幾秒內出現 `session established`。視窗 2 執行：

```bash
ros2 topic hz /odom
```

約 20 Hz，按 Ctrl-C 結束。再看電池資料：

```bash
ros2 topic echo /battery_state --once
```

再看超音波。`1` 前、`2` 左、`3` 後、`4` 右，單位是公尺，4 m 內沒有東西時顯示 `4.0`：

```bash
for i in 1 2 3 4; do echo "ultrasound_$i"; ros2 topic echo /ultrasound_$i --once --field range; done
```

### 7-2 光達

視窗 1：

```bash
ros2 launch sllidar_ros2 amr_lidar.launch.py
```

**確認：** 視窗 1 出現兩次 `SLLidar health status : OK.`。視窗 2 分別執行，都約 10 Hz：

```bash
ros2 topic hz /front_scan_ori
```

```bash
ros2 topic hz /rear_scan_ori
```

用 `rviz2` 看，一次看一顆：

| | Fixed Frame（直接打字輸入） | LaserScan 的 Topic |
|---|---|---|
| 前光達 | `front_laser` | `/front_scan_ori` |
| 後光達 | `rear_laser` | `/rear_scan_ori` |

應該看得到牆面和物體的輪廓。點太細時，把 LaserScan 的 **Size (m)** 改成 `0.05`。

### 7-3 相機

視窗 1：

```bash
ros2 launch realsense2_camera rs_camera.launch.py
```

**確認：** 視窗 1 出現 `RealSense Node Is Up!`，`all` 兩次、`nurse` 三次。相機依序啟動，每顆間隔 5 秒，`all` 約需 6 秒，`nurse` 約需 11 秒。

全部就緒後，視窗 2 執行，約 1 分半鐘：

```bash
for t in front_stereo_camera/color/image_raw front_stereo_camera/depth/image_rect_raw front_stereo_camera/depth/color/points rear_stereo_camera/color/image_raw rear_stereo_camera/depth/image_rect_raw rear_stereo_camera/depth/color/points rear_stereo_camera/imu; do echo "== $t"; PYTHONUNBUFFERED=1 timeout --foreground 12 ros2 topic hz /$t 2>&1 | grep average | tail -1; done
```

`nurse` 車型再量上層相機：

```bash
for t in top_stereo_camera/color/image_raw top_stereo_camera/depth/image_rect_raw top_stereo_camera/depth/color/points; do echo "== $t"; PYTHONUNBUFFERED=1 timeout --foreground 12 ros2 topic hz /$t 2>&1 | grep average | tail -1; done
```

影像和點雲約 6 Hz，偶爾掉一兩張時會略低；IMU 約 200 Hz。某一項底下是空的，就是沒有收到資料。

用 `rviz2` 看，一次看一顆：

| | Fixed Frame | Image 的 Topic | PointCloud2 的 Topic |
|---|---|---|---|
| 前相機 | `front_stereo_camera_link` | `/front_stereo_camera/color/image_raw` | `/front_stereo_camera/depth/color/points` |
| 後相機 | `rear_stereo_camera_link` | `/rear_stereo_camera/color/image_raw` | `/rear_stereo_camera/depth/color/points` |
| 上層相機（只有 `nurse`） | `top_stereo_camera_link` | `/top_stereo_camera/color/image_raw` | `/top_stereo_camera/depth/color/points` |

應該看得到彩色影像，以及有顏色的點雲。同時確認每顆相機的序號沒有填錯。

## 步驟 8：全部一起啟動

每個程式各用一個視窗，都在 container 裡執行：

| 視窗 | 指令 |
|---|---|
| 1 | `ros2 run micro_ros_agent micro_ros_agent serial --dev /dev/ttyACM0` |
| 2 | `ros2 launch sllidar_ros2 amr_lidar.launch.py` |
| 3 | `ros2 launch realsense2_camera rs_camera.launch.py` |
| 4 | `ros2 launch amr_description display.launch.py variant:=all` |

視窗 4 會開 RViz 顯示車體模型。`variant` 依車型選 `all` 或 `nurse`。不需要畫面時加上 `rviz:=false`。

**確認：** 再開一個視窗，量主要的 topic，約 1 分鐘：

```bash
for t in odom front_scan_ori rear_scan_ori front_stereo_camera/depth/image_rect_raw rear_stereo_camera/depth/image_rect_raw rear_stereo_camera/imu; do echo "== $t"; PYTHONUNBUFFERED=1 timeout --foreground 10 ros2 topic hz /$t 2>&1 | grep average | tail -1; done
```

| Topic | 預期 |
|---|---|
| `/odom` | 約 20 Hz |
| `/front_scan_ori`、`/rear_scan_ori` | 約 10 Hz |
| `/front_stereo_camera/depth/image_rect_raw`、`/rear_stereo_camera/depth/image_rect_raw` | 約 6 Hz。`nurse` 的 `/top_stereo_camera/depth/image_rect_raw` 也是 |
| `/rear_stereo_camera/imu` | 約 200 Hz |

在 RViz 把 **Fixed Frame** 設成 `base_link`，加入 `/front_scan_ori`、`/rear_scan_ori` 和 `/ultrasound_1`～`/ultrasound_4`，資料會畫在車體周圍的正確位置。

## 步驟 9：結束

1. 每個視窗按 Ctrl-C，等提示字元回來。停相機時可能出現 `failed to terminate '5' seconds after receiving 'SIGINT'` 和 `process has died`，不影響下次啟動。
2. 在**主機上**停掉 container。編譯結果和設定都會保留：

   ```bash
   docker stop amr_ros2_dev
   ```

3. 要恢復步驟 1-3 停掉的 container，在**主機上**執行 `docker start <container_name>`。

下次使用時，做步驟 1-3，在**主機上**執行 `docker start amr_ros2_dev`，再做步驟 8 就好。重開機後 container 不會自動啟動。

## 疑難排解

| 症狀 | 處理方式 |
|---|---|
| `session established` 出現了，`ros2 topic list` 卻沒有 `/odom` | `ROS_DOMAIN_ID` 和 CCU 不同。在 container 裡用 `echo $ROS_DOMAIN_ID` 確認是 99。不是的話，移除 container，照步驟 4 重新建立 |
| `ros2 topic echo` 讀 `/info_lc_*` 時出現 `The message type ... is invalid` | 視窗沒有載入 `lower_computer_ccu_msgs`。確認步驟 5 的編譯成功，再開一個新的視窗。欄位說明見 [micro_ros 的 README](https://github.com/adata-ai/micro_ros) 的「CCU 自訂訊息」 |
| Agent 開不了 `/dev/ttyACM0` | 有另一個 Agent 正在使用。用 `docker ps` 檢查其他 container |
| Agent 一直沒有 `session established` | 確認 CCU 有上電，並重新插拔 USB 或重新上電 |
| 光達節點一直結束又重啟 | 光達連不上。先 `ping` 它的 IP。連得上之後會自動恢復，不用重新 launch |
| `rs-enumerate-devices -s` 找不到相機 | 相機可能被其他程式使用，見步驟 1-3。仍然找不到時，重新插拔相機或重開機 |
| 有影像，但沒有 IMU | 檢查 kernel patch，見步驟 1-1 |
| RViz 開不起來 | 在**主機上**執行 `xhost +local:`，再重開一次。畫面會出現在接在 MIC-732 上的螢幕，不會出現在 ssh 連線的電腦 |
| RViz 開了，但沒有點 | **Fixed Frame** 還是 `map`。改成該感測器的 frame，見步驟 7 |
| 點雲兩側比深度影像窄 | 這是目前設定的結果：點雲用彩色影像上色，彩色視野外的點不會發布 |
