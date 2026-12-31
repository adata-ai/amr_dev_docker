#!/bin/bash
# Checks an amr_ros2_dev image from the inside. It runs as the image's default user,
# fed through stdin by test_image.sh:
#   docker run --rm -i <image> bash -s < scripts/ci/image_test.sh
# It checks what the image provides, then clones the four repositories at the
# versions pinned in the image, builds them, and runs the one launch that needs no
# hardware. Cameras, LiDARs and the CCU are left to the field test.
set -euo pipefail

VERSIONS=/etc/amr_ros2_dev/versions
WS="$HOME/ci_ws"

step() { echo; echo "=== $*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

# The script arrives on stdin (bash -s); wrapping it in a function makes bash read
# all of it before running anything, so no command can swallow the rest of it.
main() {
    step "Container user"
    [[ "$(id -un)" == amr ]] || fail "the default user is $(id -un), expected amr"
    [[ "$(id -u):$(id -g)" == 1000:1001 ]] || fail "UID:GID is $(id -u):$(id -g), expected 1000:1001"
    for group in sudo dialout video plugdev; do
        id -nG | tr ' ' '\n' | grep -qx "$group" || fail "amr is not in the $group group"
    done
    sudo -n true || fail "sudo asks for a password"
    echo "amr $(id -u):$(id -g), groups: $(id -nG)"

    step "Shell setup"
    grep -q 'source /opt/ros/humble/setup.bash' /etc/bash.bashrc \
        || fail "/etc/bash.bashrc does not source ROS 2"
    grep -q 'ROS_WS/install/setup.bash' /etc/bash.bashrc \
        || fail "/etc/bash.bashrc does not source the workspace"
    # setup.bash reads unset variables
    set +u
    # shellcheck disable=SC1091
    source /opt/ros/humble/setup.bash
    set -u
    for cmd in ros2 rviz2 colcon rosdep git rs-enumerate-devices; do
        command -v "$cmd" > /dev/null || fail "$cmd is not installed"
    done
    echo "ros2, rviz2, colcon, rosdep, git and rs-enumerate-devices found"

    step "Pinned versions"
    [[ -f "$VERSIONS" ]] || fail "$VERSIONS is missing"
    cat "$VERSIONS"

    step "librealsense"
    want=$(awk '$1 == "librealsense" {print $2}' "$VERSIONS")
    want=${want#v}
    got=$(rs-enumerate-devices --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1 || true)
    [[ "$got" == "$want" ]] || fail "rs-enumerate-devices reports '$got', expected $want"
    echo "librealsense $got"
    # rosdep skips librealsense2, so apt must not have installed a second SDK
    apt_sdk=$(dpkg-query -W -f='${Package} ${Status}\n' 2> /dev/null \
        | awk '$1 ~ /librealsense2/ && $NF == "installed" {print $1}' || true)
    [[ -z "$apt_sdk" ]] || fail "apt also installed: $apt_sdk"
    echo "no librealsense2 apt package"

    step "Clone the pinned repositories"
    rm -rf "$WS"
    mkdir -p "$WS/src"
    while read -r repo ref; do
        [[ -z "$repo" || "$repo" == librealsense ]] && continue
        echo "$repo $ref"
        git clone -q --depth 1 -b "$ref" "https://github.com/adata-ai/$repo.git" "$WS/src/$repo"
    done < "$VERSIONS"

    step "rosdep check"
    rosdep update --rosdistro humble > /dev/null
    rosdep check --from-paths "$WS/src" --ignore-src --rosdistro humble \
        --skip-keys librealsense2 \
        || fail "rosdep check found dependencies that the image does not install"

    step "colcon build"
    cd "$WS"
    colcon build --event-handlers console_cohesion+ \
        --cmake-args -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF
    set +u
    # shellcheck disable=SC1091
    source install/setup.bash
    set -u
    echo "$(colcon list --names-only | wc -l) packages built"

    step "realsense2_camera uses the source-built SDK"
    lib=$(find install/realsense2_camera -name 'librealsense2_camera*.so' | head -n 1)
    [[ -n "$lib" ]] || fail "librealsense2_camera.so was not built"
    sdk=$(ldd "$lib" | awk '/librealsense2\.so/ {print $3}')
    [[ "$sdk" == /usr/local/lib/* ]] || fail "$lib links '$sdk', expected /usr/local/lib"
    echo "$lib -> $sdk"

    step "Executables"
    ros2 pkg executables realsense2_camera | grep -qx 'realsense2_camera realsense2_camera_node' \
        || fail "realsense2_camera_node is missing"
    ros2 pkg executables sllidar_ros2 | grep -qx 'sllidar_ros2 sllidar_node' \
        || fail "sllidar_node is missing"
    ros2 pkg executables micro_ros_agent | grep -qx 'micro_ros_agent micro_ros_agent' \
        || fail "micro_ros_agent is missing"
    echo "realsense2_camera_node, sllidar_node and micro_ros_agent found"

    step "amr_description launch without RViz"
    # Each variant gets its own ROS domain, so a robot_state_publisher still shutting
    # down from the previous launch cannot answer, and the model must carry the
    # variant's robot name, so a variant:= that is ignored also fails.
    domain=40
    for variant in all nurse; do
        domain=$((domain + 1))
        log="/tmp/launch_$variant.log"
        ROS_DOMAIN_ID=$domain ros2 launch amr_description display.launch.py \
            variant:="$variant" rviz:=false > "$log" 2>&1 &
        pid=$!
        expected="<robot name=\"amr50_$variant\""
        description=""
        for _ in $(seq 1 30); do
            description=$(ROS_DOMAIN_ID=$domain ros2 param get /robot_state_publisher \
                robot_description 2> /dev/null || true)
            [[ "$description" == *"$expected"* ]] && break
            sleep 1
        done
        kill -TERM "$pid" 2> /dev/null || true
        wait "$pid" 2> /dev/null || true
        if [[ "$description" != *"$expected"* ]]; then
            cat "$log"
            fail "robot_state_publisher did not publish the amr50_$variant model"
        fi
        echo "variant $variant: amr50_$variant, $(grep -o '<link ' <<< "$description" | wc -l) links"
    done

    echo
    echo "All image checks passed."
}

main
