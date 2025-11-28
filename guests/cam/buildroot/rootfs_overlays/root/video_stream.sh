#!/bin/sh

# Default variables
WIDTH=640
HEIGHT=480
FRAMERATE=30
ROTATION=180
HOST_IP=192.168.1.37
PORT=5000
DEV=video0

# Check if gst-launch-1.0 is installed
if ! command -v gst-launch-1.0; then
    echo "Error: gst-launch-1.0 is not installed or not in PATH."
    exit 1
fi

gst-launch-1.0 -v v4l2src device=/dev/${DEV} ! image/jpeg,width=${WIDTH},height=${HEIGHT},framerate=${FRAMERATE}/1 ! jpegdec ! videoconvert ! x264enc bitrate=10000 tune=zerolatency ! rtph264pay config-interval=10 pt=96 ! udpsink host=${HOST_IP} port=${PORT}
