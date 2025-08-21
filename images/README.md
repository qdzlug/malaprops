# Images Directory

This directory should contain:

## Required Files

1. **OVMF_CODE.fd** - UEFI bootrom for VMs
   - Download from OVMF releases or build from source
   - Required for UEFI boot support

2. **VM disk images** (examples)
   - ubuntu-24.04.raw - Ubuntu 24.04 cloud image (converted from qcow2)
   - ubuntu-22.04.raw - Ubuntu 22.04 cloud image
   - Other OS images in raw format

## Image Conversion

Convert qcow2 images to raw format:

```bash
# On Linux
qemu-img convert -f qcow2 -O raw input.img output.raw

# Using Docker on Helios
docker run --rm -v "$PWD:/work" kwart/qemu-img \
  qemu-img convert -f qcow2 -O raw /work/input.img /work/output.raw
```

## Sources

- Ubuntu Cloud Images: https://cloud-images.ubuntu.com/
- OVMF Firmware: https://github.com/tianocore/edk2/releases
- Other cloud images from respective distributions

**Note:** These files are not committed to git due to size constraints.