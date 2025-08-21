# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a simple project for running VMs using propolis-standalone on older Helios systems that don't support newer CPU instructions (post-2012). The project facilitates VM management using ZFS volumes and Propolis virtualization.

## Architecture

- **bin/**: Directory for binaries (currently empty, expects `propolis-standalone` binary)
- **scripts/**: Shell scripts for VM image management
  - `import-raw-img.sh`: Imports raw disk images into ZFS volumes

## Key Components

### Image Import System
The `scripts/import-raw-img.sh` script handles importing cloud images into ZFS volumes:
- Creates ZFS volumes in the configured dataset (default: `rpool/instances`)
- Handles image size rounding to 4K boundaries
- Creates base snapshots for cloning
- Supports forced recreation with `FORCE` environment variable

## Environment Variables

- `FALCON_DATASET`: ZFS dataset for VM instances (default: `rpool/instances`)
- `FORCE`: Set to force recreation of existing ZFS volumes

## Required Dependencies

The project requires these external components:
- Propolis Standalone binary (place in `bin/propolis-standalone`)
- Sercons for serial console access
- OVMF bootrom
- Cloud images (tested with Ubuntu)
- Optional: cloud-init images

## Complete VM Setup Workflow

### 1. Prepare Ubuntu Cloud Image
Download Ubuntu cloud image and convert from qcow2 to raw format:
```bash
# Download from https://cloud-images.ubuntu.com/noble/current/
docker run --rm -v "$PWD:/work" kwart/qemu-img \
  qemu-img convert -f qcow2 -O raw /work/noble-server-cloudimg-amd64.img /work/ubuntu-24.04.raw
```

### 2. Import Image to ZFS
Use the import script to create a ZFS volume:
```bash
./scripts/import-raw-img.sh ./ubuntu-24.04.raw quasar01
```

### 3. Create NoCloud Seed (Cloud-Init)
Create `seed/` directory with cloud-init configuration:

**meta-data:**
```yaml
instance-id: iid-ubuntu
local-hostname: ubuntu
```

**user-data:**
```yaml
#cloud-config
users:
  - name: ubuntu
    ssh_authorized_keys:
      - ssh-ed25519 AAAA...your_pubkey_here...
    sudo: ["ALL=(ALL) NOPASSWD:ALL"]
    shell: /bin/bash
```

Build ISO:
```bash
genisoimage -output seed.iso -volid cidata -joliet -rock seed/meta-data seed/user-data
```

### 4. Configure Networking
Create VNIC for VM networking:
```bash
pfexec dladm create-vnic -l e1000g0 vnic_prop0
```

### 5. Create Propolis Configuration
Example `ubu.toml`:
```toml
[main]
name   = "ubuntu-standalone"
cpus   = 4
memory = 4096
bootrom = "/opt/ovmf/OVMF_CODE.fd"

[block_dev.disk0]
type = "file"
path = "/dev/zvol/rdsk/rpool/instances/img/quasar01"

[block_dev.seed]
type      = "file"
path      = "/path/to/seed.iso"
read_only = true

[dev.disk0]
driver    = "pci-nvme"
block_dev = "disk0"
pci-path  = "0.5.0"

[dev.seed]
driver    = "pci-virtio-blk"
block_dev = "seed"
pci-path  = "0.7.0"

[dev.net0]
driver   = "pci-virtio-viona"
vnic     = "vnic_prop0"
pci-path = "0.6.0"
```

### 6. Launch VM and Connect
Start the VM:
```bash
pfexec ./bin/propolis-standalone ubu.toml
```

Connect to serial console:
```bash
# Using sercons (recommended)
sercons /path/to/socket

# Or find socket automatically with vm-manager
./scripts/vm-manager.sh console vm-name
```

## VM Configuration Workflows

### Single VM Setup (Recommended)
Interactive configuration with full TOML + cloud-init generation:
```bash
# Configure one VM with guided prompts
./scripts/configure-vm.sh

# Prompts for:
# - VM name, CPU, memory
# - Network configuration (VNIC creation)
# - Storage (import image or clone existing)
# - Cloud-init (user, password, SSH keys, packages)
# - Generates complete TOML configuration
```

### Batch VM Setup (For Multiple Similar VMs)
Configure multiple VMs with shared settings:
```bash
# Configure multiple VMs with shared configuration
./scripts/configure-multiple-vms.sh

# Prompts for shared settings, then VM names
# Uses ZFS cloning for fast deployment
# Generates individual configs for each VM
```

### Legacy YAML Deploy (Alternative)
```bash
# 1. Create config file from example
cp example-vm-config.yaml my-vms.yaml
# Edit my-vms.yaml with your VMs

# 2. Deploy all VMs
./scripts/vm-manager.sh deploy my-vms.yaml

# 3. Start VMs
./scripts/vm-manager.sh start web01
./scripts/vm-manager.sh start web02
./scripts/vm-manager.sh start db01
```

### VM Management Commands
```bash
# Deploy VMs from config
./scripts/vm-manager.sh deploy config.yaml

# Start/manage individual VMs
./scripts/vm-manager.sh start <vm-name>
./scripts/vm-manager.sh console <vm-name>
./scripts/vm-manager.sh cleanup <vm-name>

# Status and listing
./scripts/vm-manager.sh list
./scripts/vm-manager.sh status
```

### Cloud-Init NoCloud Configuration
The enhanced scripts support full cloud-init configuration:

**Features:**
- User creation with hashed passwords or SSH-only access
- Passwordless sudo setup
- Package installation and system updates
- SSH key configuration
- Custom hostname and timezone
- Automatic service enablement
- Custom MOTD and file creation

**Format:** Uses propolis native NoCloud support (no ISO required):
```toml
[block_dev.cloudinit_be]
type = "cloudinit"

[cloudinit]
user-data = '''#cloud-config
users:
  - name: username
    ssh_authorized_keys: [...]
    sudo: 'ALL=(ALL) NOPASSWD:ALL'
    # ...
'''
meta-data = '''instance-id: iid-vm-name
local-hostname: hostname'''
```

### Linux-Required Tasks (Old Helios Tooling)
Due to aging Helios tooling, these tasks must be done on Linux:
- **qemu-img conversion** (qcow2 → raw format)
- **yq installation** (YAML parsing): `go install github.com/mikefarah/yq/v4@latest`

Docker alternatives for Helios:
```bash
# For qemu-img conversion
docker run --rm -v "$PWD:/work" kwart/qemu-img qemu-img convert -f qcow2 -O raw /work/input.img /work/output.raw
```

## Key Tools and Technologies

- **propolis-standalone**: Oxide's Rust-based hypervisor
- **ZFS zvols**: VM disk storage with snapshot support
- **cloud-init NoCloud**: Ubuntu guest configuration system
- **dladm VNICs**: Virtual network interfaces for VM networking
- **genisoimage**: Creates cloud-init configuration ISOs (Linux required)
- **yq**: YAML parsing for automation
- **sercons**: Serial console access (from jclulow/vmware-sercons)

## ZFS Integration

Images are stored as ZFS volumes under `$FALCON_DATASET/img/<name>`:
- Block device access: `/dev/zvol/dsk/$dataset/img/$name`
- Raw device access: `/dev/zvol/rdsk/$dataset/img/$name`
- Base snapshots created as `@base` for efficient cloning