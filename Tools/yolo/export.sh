#!/bin/sh
# Exports an Ultralytics YOLO pose model to Core ML and puts it where the app
# and sprintbench look for it: App/Resources/<model>.mlpackage
#
#     Tools/yolo/export.sh                 yolo26s-pose, the default
#     Tools/yolo/export.sh yolo26m-pose    a larger, slower, more exact one
#     Tools/yolo/export.sh yolo11s-pose    the previous generation
#
# After it runs, build the app again and choose YOLO in Settings. The file's
# name is what each run records as its pose model.
#
# Needs uv (https://docs.astral.sh/uv). The first run downloads Ultralytics,
# PyTorch and coremltools (a few gigabytes, kept in uv's cache) and the model
# weights (tens of megabytes).
#
# Licence: Ultralytics models are AGPL-3.0. Testing on your own devices is
# fine. An app given to others with the model inside needs their Enterprise
# licence. Take the file out of App/Resources to build without it.
#
# numpy is held below 2: with numpy 2, coremltools 9.0 fails the export with
# "only 0-dimensional arrays can be converted to Python scalars".
set -eu

model="${1:-yolo26s-pose}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
destination="$root/App/Resources"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cd "$work"
uvx --python 3.12 --from ultralytics --with coremltools --with "numpy<2" \
    yolo export model="$model.pt" format=coreml imgsz=640

if [ ! -d "$model.mlpackage" ]; then
    echo "The export did not produce $model.mlpackage" >&2
    exit 1
fi

mkdir -p "$destination"
# One pose model at a time, so there is no doubt which one a run used.
rm -rf "$destination"/[Yy][Oo][Ll][Oo]*pose*.mlpackage
mv "$model.mlpackage" "$destination/"
echo "Wrote $destination/$model.mlpackage"
