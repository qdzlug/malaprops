# VM Setup Cheat Sheet

## 🚀 New Recommended Workflow

### Single VM Configuration (Interactive)
```bash
./scripts/configure-vm.sh
# Guides through: hardware, network, storage, cloud-init
# Generates complete TOML + cloud-init configuration
```

### Multiple VMs with Shared Settings
```bash
./scripts/configure-multiple-vms.sh
# Configure shared settings, then list VM names
# Uses ZFS cloning for fast deployment
```

### Start & Access VMs
```bash
./scripts/start-vm.sh vm-name              # Start VM
./scripts/vm-manager.sh console vm-name    # Console access
```

## Manual Setup (Legacy)

### 1. Convert Image (Linux/Docker)
```bash
docker run --rm -v "$PWD:/work" kwart/qemu-img qemu-img convert -f qcow2 -O raw /work/input.img /work/output.raw
```

### 2. Import to ZFS
```bash
./scripts/import-raw-img.sh ./ubuntu-24.04.raw vm-name
```

### 3. Cloud-Init Files
```bash
mkdir seed
cat > seed/meta-data << EOF
instance-id: iid-ubuntu
local-hostname: hostname
EOF

cat > seed/user-data << 'EOF'
#cloud-config
users:
  - name: ubuntu
    ssh_authorized_keys:
      - ssh-ed25519 AAAA...
    sudo: ["ALL=(ALL) NOPASSWD:ALL"]
    shell: /bin/bash
EOF
```

### 4. Build Seed ISO (Linux)
```bash
genisoimage -output seed.iso -volid cidata -joliet -rock seed/meta-data seed/user-data
```

### 5. Create VNIC
```bash
pfexec dladm create-vnic -l e1000g0 vnic_name
```

### 6. Launch VM
```bash
pfexec ./bin/propolis-standalone config.toml
```

### 7. Console Access
```bash
# Find and connect automatically
./scripts/vm-manager.sh console vm-name

# Manual connection with sercons
sercons /path/to/socket
```

## Quick TOML Template
```toml
[main]
name = "vm-name"
cpus = 4
memory = 4096
bootrom = "/opt/ovmf/OVMF_CODE.fd"

[block_dev.disk0]
type = "file"
path = "/dev/zvol/rdsk/rpool/instances/img/VM_NAME"

[block_dev.seed]
type = "file"
path = "/path/to/seed.iso"
read_only = true

[dev.disk0]
driver = "pci-nvme"
block_dev = "disk0"
pci-path = "0.5.0"

[dev.seed]
driver = "pci-virtio-blk"
block_dev = "seed"
pci-path = "0.7.0"

[dev.net0]
driver = "pci-virtio-viona"
vnic = "VNIC_NAME"
pci-path = "0.6.0"
```

## Linux Tasks (Due to Old Helios Tooling)
- qemu-img conversion (qcow2 → raw)
- genisoimage (cloud-init ISO creation)
- Modern container tools if needed