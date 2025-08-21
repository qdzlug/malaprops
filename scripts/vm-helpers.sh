#!/bin/bash
# Helper functions for VM management

dataset="${FALCON_DATASET:-rpool/instances}"
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

create_vnic() {
  local vnic_name="$1"
  local physical_nic="$2"
  
  if dladm show-vnic "$vnic_name" >/dev/null 2>&1; then
    echo "    ℹ️  VNIC $vnic_name already exists"
  else
    echo "    🔗 Creating VNIC $vnic_name on $physical_nic"
    pfexec dladm create-vnic -l "$physical_nic" "$vnic_name"
  fi
}

generate_cloud_init() {
  local vm_name="$1"
  local config_file="$2"
  local vm_index="$3"
  
  local seed_dir="$project_root/seed-$vm_name"
  mkdir -p "$seed_dir"
  
  # Extract cloud-init config
  local hostname=$(yq ".vms[$vm_index].hostname // \"$vm_name\"" "$config_file")
  local ssh_key=$(yq ".vms[$vm_index].ssh_key // .default_ssh_key" "$config_file")
  local username=$(yq ".vms[$vm_index].username // \"ubuntu\"" "$config_file")
  
  # Generate meta-data
  cat > "$seed_dir/meta-data" << EOF
instance-id: iid-$vm_name
local-hostname: $hostname
EOF

  # Generate user-data
  cat > "$seed_dir/user-data" << EOF
#cloud-config
users:
  - name: $username
    ssh_authorized_keys:
      - $ssh_key
    sudo: ["ALL=(ALL) NOPASSWD:ALL"]
    shell: /bin/bash

# Set timezone
timezone: UTC

# Install basic packages
packages:
  - htop
  - curl
  - wget
  - vim

# Enable SSH
ssh_pwauth: false
disable_root: true

# Run commands on first boot
runcmd:
  - echo "VM $vm_name initialized" > /var/log/vm-init.log
EOF

  # Build ISO (this needs to run on Linux due to old Helios genisoimage)
  local seed_iso="$project_root/seed-$vm_name.iso"
  echo "    📀 Building cloud-init ISO (requires Linux/Docker)"
  echo "    Run this on Linux: genisoimage -output $seed_iso -volid cidata -joliet -rock $seed_dir/meta-data $seed_dir/user-data"
  echo "    Or use Docker: docker run --rm -v \$PWD:/work -w /work ubuntu:latest bash -c 'apt-get update && apt-get install -y genisoimage && genisoimage -output $seed_iso -volid cidata -joliet -rock $seed_dir/meta-data $seed_dir/user-data'"
}

generate_propolis_config() {
  local vm_name="$1"
  local cpu_count="$2"
  local memory_mb="$3"
  local vnic_name="$4"
  
  local config_dir="$project_root/configs"
  mkdir -p "$config_dir"
  
  local config_file="$config_dir/$vm_name.toml"
  local seed_iso="$project_root/seed-$vm_name.iso"
  
  cat > "$config_file" << EOF
[main]
name = "$vm_name"
cpus = $cpu_count
memory = $memory_mb
bootrom = "$project_root/images/OVMF_CODE.fd"

[block_dev.disk0]
type = "file"
path = "/dev/zvol/rdsk/$dataset/img/$vm_name"

[block_dev.seed]
type = "file"
path = "$seed_iso"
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
vnic = "$vnic_name"
pci-path = "0.6.0"
EOF

  echo "    📄 Generated config: $config_file"
}

# Cleanup function to remove VMs
cleanup_vm() {
  local vm_name="$1"
  
  echo "🧹 Cleaning up VM: $vm_name"
  
  # Remove ZFS volume
  if zfs list "$dataset/img/$vm_name" >/dev/null 2>&1; then
    echo "  🗑️  Removing ZFS volume"
    pfexec zfs destroy -r "$dataset/img/$vm_name"
  fi
  
  # Remove VNIC (optional - might be shared)
  local vnic_name="vnic_$vm_name"
  if dladm show-vnic "$vnic_name" >/dev/null 2>&1; then
    echo "  🔗 Removing VNIC $vnic_name"
    pfexec dladm delete-vnic "$vnic_name"
  fi
  
  # Remove generated files
  rm -rf "$project_root/seed-$vm_name"
  rm -f "$project_root/seed-$vm_name.iso"
  rm -f "$project_root/configs/$vm_name.toml"
  
  echo "  ✅ Cleanup complete"
}

# Start VM function
start_vm() {
  local vm_name="$1"
  echo "🚀 Use the dedicated start script instead:"
  echo "   $project_root/scripts/start-vm.sh $vm_name"
  echo ""
  echo "This ensures proper console socket isolation."
}

# Connect to VM console
connect_console() {
  local vm_name="$1"
  
  # Check if sercons is available
  if ! command -v sercons >/dev/null 2>&1; then
    echo "Error: sercons not found in PATH" >&2
    echo "Please install sercons from: https://github.com/jclulow/vmware-sercons" >&2
    echo "Build with: make && cp sercons /usr/local/bin/" >&2
    exit 1
  fi
  
  # Try common socket paths for propolis console
  local socket_paths=(
    "$project_root/vm-instances/$vm_name/ttya"
    "$project_root/ttya-$vm_name"
    "$project_root/$vm_name-ttya"
    "/tmp/propolis-$vm_name-ttya"
    "/tmp/$vm_name-ttya"
    "$project_root/propolis-$vm_name/ttya"
  )
  
  local found_socket=""
  for socket_path in "${socket_paths[@]}"; do
    if [[ -S "$socket_path" ]]; then
      found_socket="$socket_path"
      break
    fi
  done
  
  if [[ -z "$found_socket" ]]; then
    echo "Error: Console socket not found. Checked paths:" >&2
    for path in "${socket_paths[@]}"; do
      echo "  - $path" >&2
    done
    echo "" >&2
    echo "Is the VM running? Check with:" >&2
    echo "  ps -ef | grep propolis-standalone" >&2
    echo "  find $project_root /tmp -name '*ttya*' -o -name '*$vm_name*' 2>/dev/null" >&2
    exit 1
  fi
  
  echo "🖥️  Connecting to $vm_name console via $found_socket"
  echo "     (Use sercons escape sequences to exit: ~~. or ~?"
  sercons "$found_socket"
}