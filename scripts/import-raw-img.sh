#!/bin/bash
set -o errexit -o pipefail -o nounset
set -o xtrace

dataset="${FALCON_DATASET:-rpool/instances}"

if [[ $# -ne 2 ]]; then
  echo "usage: import-raw-img <file> <name>" >&2
  exit 1
fi

file="$1"
name="$2"

# Optional: force re-create
if [[ -n "${FORCE+x}" ]]; then
  echo "Deleting $name image"
  pfexec zfs destroy -r "$dataset/img/$name" || true
fi

# Create zvol if it doesn't exist
if [[ ! -b "/dev/zvol/dsk/$dataset/img/$name" ]]; then
  echo "Creating ZFS volume $name"
  fsize=$(wc -c <"$file")
  # round up to 4K
  vsize=$(( fsize + 4096 - (fsize % 4096) ))
  pfexec zfs create -p -V "$vsize" -o volblocksize=4k "$dataset/img/$name"

  echo "Copying contents of image into volume"
  if dd --version >/dev/null 2>&1; then
    # GNU dd available
    pfexec dd if="$file" of="/dev/zvol/rdsk/$dataset/img/$name" bs=1M status=progress
  elif command -v pv >/dev/null 2>&1; then
    # use pv for progress
    pv "$file" | pfexec dd of="/dev/zvol/rdsk/$dataset/img/$name" bs=1M 
  else
    # plain dd
    pfexec dd if="$file" of="/dev/zvol/rdsk/$dataset/img/$name" bs=1M 
  fi

  echo "Creating base image snapshot"
  pfexec zfs snapshot "$dataset/img/$name@base"
fi

echo "Imported $name at /dev/zvol/{dsk,rdsk}/$dataset/img/$name (snapshot @base)"
