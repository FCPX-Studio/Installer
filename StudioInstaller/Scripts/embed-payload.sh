#!/bin/sh
# Copies the product payload into the installer's SharedSupport folder, preserving the folder
# hierarchy (Xcode's synchronized folders would flatten the Motion Templates).
#
# Add as a "Run Script" build phase of each installer target:
#   "${SRCROOT}/Scripts/embed-payload.sh"
# The PAYLOAD_DIR build setting of the target selects the product, e.g.
#   PAYLOAD_DIR = $(SRCROOT)/Payload/Depth Studio
# Expected layout (filled by each product's release pipeline):
#   Payload/Depth Studio/Depth Studio.app            (signed + notarized FxPlug container)
#   Payload/Depth Studio/Motion Templates/Effects/Depth Studio/
#   Payload/Quiet/Quiet.app                        (signed + notarized Audio Unit container)
# Its content lands in Contents/SharedSupport/Payload, where the paths of Product.json point.
set -eu

if [ -z "${PAYLOAD_DIR:-}" ]; then
    echo "error: the PAYLOAD_DIR build setting is not set for target ${TARGET_NAME}"
    exit 1
fi

SOURCE="${PAYLOAD_DIR}"
DESTINATION="${TARGET_BUILD_DIR}/${SHARED_SUPPORT_FOLDER_PATH}/Payload"

if [ ! -d "${SOURCE}" ]; then
    echo "warning: ${SOURCE} not found, the installer has no payload"
    exit 0
fi

mkdir -p "${DESTINATION}"
# -a keeps symlinks/permissions (required inside .app bundles); --delete drops stale files.
# Excluding ._* and .DS_Store avoids breaking the embedded app's code signature.
rsync -a --delete --exclude ".DS_Store" --exclude "._*" "${SOURCE}/" "${DESTINATION}/"
