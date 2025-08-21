#!/bin/bash
set -o errexit -o pipefail -o nounset

# Configure multiple VMs with shared settings

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(dirname "$script_dir")"

echo "🖥️  Batch VM Configuration Wizard"
echo "================================"
echo ""

# Get base configuration that applies to all VMs
echo "📊 Shared Hardware Configuration"
echo "==============================="

# CPU count
while true; do
  read -p "Number of vCPUs for each VM [4]: " vcpus
  vcpus=${vcpus:-4}
  if [[ "$vcpus" =~ ^[0-9]+$ && "$vcpus" -gt 0 && "$vcpus" -le 32 ]]; then
    break
  fi
  echo "Please enter a number between 1 and 32"
done

# Memory
while true; do
  read -p "Memory in GB for each VM [16]: " memory_gb
  memory_gb=${memory_gb:-16}
  if [[ "$memory_gb" =~ ^[0-9]+$ && "$memory_gb" -gt 0 && "$memory_gb" -le 128 ]]; then
    memory_mb=$((memory_gb * 1024))
    break
  fi
  echo "Please enter a number between 1 and 128 GB"
done

# Network config
echo ""
echo "🌐 Shared Network Configuration"
echo "==============================="

dladm show-phys | grep -v "^LINK" | awk '{print "Available: " $1}'
read -p "Physical interface [e1000g0]: " physical_nic
physical_nic=${physical_nic:-e1000g0}

# Cloud-init shared config
echo ""
echo "🌤️  Shared Cloud-Init Configuration"
echo "==================================="

read -p "Username to create [ubuntu]: " username
username=${username:-ubuntu}

# SSH key
while true; do
  read -p "SSH public key (required): " ssh_key
  if [[ -n "$ssh_key" && "$ssh_key" =~ ^(ssh-|ecdsa-|ssh-dss) ]]; then
    break
  fi
  echo "Please enter a valid SSH public key"
done

# Password option
echo ""
echo "Password options:"
echo "1) Same password for all VMs"
echo "2) SSH key only (no password login)"
read -p "Choose [2]: " pass_option
pass_option=${pass_option:-2}

if [[ "$pass_option" == "1" ]]; then
  while true; do
    read -s -p "Enter password for $username: " password
    echo
    read -s -p "Confirm password: " password2
    echo
    if [[ "$password" == "$password2" ]]; then
      break
    fi
    echo "Passwords don't match, try again"
  done
  
  if command -v openssl >/dev/null 2>&1; then
    hashed_password=$(openssl passwd -6 "$password")
    password_config="hashed_passwd: '$hashed_password'"
    lock_passwd="false"
    ssh_pwauth="true"
  else
    password_config="passwd: '$password'"
    lock_passwd="false"
    ssh_pwauth="true"
  fi
else
  password_config=""
  lock_passwd="true"
  ssh_pwauth="false"
fi

# Packages
read -p "Packages to install (space-separated) [curl wget vim htop]: " packages
packages=${packages:-"curl wget vim htop"}

# VM list
echo ""
echo "📝 VM List Configuration"
echo "======================="

echo "Enter VM names (one per line, empty line to finish):"
vm_names=()
while true; do
  read -p "VM name: " vm_name
  if [[ -z "$vm_name" ]]; then
    break
  fi
  if [[ "$vm_name" =~ ^[a-zA-Z0-9_-]+$ ]]; then
    vm_names+=("$vm_name")
    echo "  Added: $vm_name"
  else
    echo "  Invalid name (use letters, numbers, underscore, dash only)"
  fi
done

if [[ ${#vm_names[@]} -eq 0 ]]; then
  echo "No VMs specified, exiting"
  exit 0
fi

# Storage source
echo ""
echo "💾 Storage Configuration"
echo "======================"
echo "1) Clone from existing VM (fastest)"
echo "2) Import from image file (slower)"
read -p "Choose storage method [1]: " storage_method
storage_method=${storage_method:-1}

case "$storage_method" in
  1)
    echo ""
    echo "Available VM volumes to clone:"
    dataset="${FALCON_DATASET:-rpool/instances}"
    zfs list -H -t volume | grep "$dataset/img/" | awk '{print "  - " $1}' | sed "s|$dataset/img/||" || echo "  (no volumes found)"
    read -p "Source VM name to clone: " source_vm
    source_zfs="$dataset/img/$source_vm"
    if ! zfs list "$source_zfs@base" >/dev/null 2>&1; then
      echo "❌ Source VM $source_vm does not have @base snapshot"
      exit 1
    fi
    ;;
  2)
    echo ""
    echo "Available images:"
    find "$project_root/images" -name "*.raw" -printf "  - %f\n" 2>/dev/null || echo "  (no .raw files found)"
    read -p "Image file path: " image_path
    if [[ ! -f "$image_path" ]]; then
      echo "❌ Image file not found: $image_path"
      exit 1
    fi
    ;;
esac

# Summary
echo ""
echo "📋 Batch Configuration Summary"
echo "=============================="
echo "VMs to create: ${#vm_names[@]}"
for vm in "${vm_names[@]}"; do
  echo "  - $vm"
done
echo "vCPUs: $vcpus each"
echo "Memory: ${memory_gb}GB each"
echo "User: $username"
echo "Physical NIC: $physical_nic"
echo "Packages: $packages"
echo ""

read -p "Create all ${#vm_names[@]} VMs? [Y/n]: " confirm
if [[ "$confirm" =~ ^[Nn] ]]; then
  echo "Configuration cancelled"
  exit 0
fi

# Create all VMs
echo ""
echo "🔧 Creating ${#vm_names[@]} VMs..."

failed_vms=()
success_count=0

for vm_name in "${vm_names[@]}"; do
  echo ""
  echo "⚙️  Configuring $vm_name..."
  
  # Create VNIC
  vnic_name="$vm_name-vnic"
  if ! dladm show-vnic "$vnic_name" >/dev/null 2>&1; then
    if pfexec dladm create-vnic -l "$physical_nic" "$vnic_name"; then
      echo "  ✅ Created VNIC: $vnic_name"
    else
      echo "  ❌ Failed to create VNIC: $vnic_name"
      failed_vms+=("$vm_name")
      continue
    fi
  else
    echo "  ✅ Using existing VNIC: $vnic_name"
  fi
  
  # Create storage
  zfs_path="$dataset/img/$vm_name"
  if ! zfs list "$zfs_path" >/dev/null 2>&1; then
    case "$storage_method" in
      1)
        if pfexec zfs clone "$source_zfs@base" "$zfs_path"; then
          echo "  ✅ Cloned storage from $source_vm"
        else
          echo "  ❌ Failed to clone storage"
          failed_vms+=("$vm_name")
          continue
        fi
        ;;
      2)
        if "$script_dir/import-raw-img.sh" "$image_path" "$vm_name" >/dev/null 2>&1; then
          echo "  ✅ Imported image to ZFS"
        else
          echo "  ❌ Failed to import image"
          failed_vms+=("$vm_name")
          continue
        fi
        ;;
    esac
  else
    echo "  ✅ Using existing storage"
  fi
  
  # Generate configuration
  config_file="$project_root/configs/$vm_name.toml"
  mkdir -p "$project_root/configs"
  
  # Cloud-init user-data
  user_data="#cloud-config
users:
  - name: $username
    ssh_authorized_keys:
      - $ssh_key
    sudo: 'ALL=(ALL) NOPASSWD:ALL'
    lock_passwd: $lock_passwd
    shell: /bin/bash"

  if [[ -n "$password_config" ]]; then
    user_data="$user_data
    $password_config"
  fi

  user_data="$user_data

hostname: $vm_name

packages:"
  for pkg in $packages; do
    user_data="$user_data
  - $pkg"
  done

  user_data="$user_data

package_update: true
package_upgrade: true

ssh_pwauth: $ssh_pwauth
disable_root: true
timezone: UTC

runcmd:
  - echo 'Cloud-init setup complete for $vm_name' > /var/log/cloud-init-complete.log
  - systemctl enable ssh
  - systemctl start ssh

write_files:
  - path: /etc/motd
    content: |
      Welcome to $vm_name
      Configured via cloud-init batch setup
    permissions: '0644'

final_message: 'System $vm_name setup complete. SSH is available.'"

  # Meta-data
  meta_data="instance-id: iid-$vm_name
local-hostname: $vm_name"

  # Save cloud-init files
  cloud_init_dir="$project_root/cloud-init/$vm_name"
  mkdir -p "$cloud_init_dir"
  echo "$user_data" > "$cloud_init_dir/user-data"
  echo "$meta_data" > "$cloud_init_dir/meta-data"

  # Generate TOML
  cat > "$config_file" << EOF
[main]
name = "$vm_name"
cpus = $vcpus
memory = $memory_mb
bootrom = "$project_root/images/OVMF_CODE.fd"

[block_dev.disk0]
type = "file"
path = "/dev/zvol/rdsk/$zfs_path"

[block_dev.cloudinit_be]
type = "cloudinit"

[cloudinit]
user-data = '''$user_data'''
meta-data = '''$meta_data'''

[dev.disk0]
driver = "pci-nvme"
block_dev = "disk0"
pci-path = "0.5.0"

[dev.cloudinit]
driver = "pci-virtio-block"
pci-path = "0.16.0"
block_dev = "cloudinit_be"

[dev.net0]
driver = "pci-virtio-viona"
vnic = "$vnic_name"
pci-path = "0.6.0"
EOF

  echo "  ✅ Generated configuration"
  ((success_count++))
done

echo ""
echo "🎉 Batch configuration complete!"
echo "✅ Successfully configured: $success_count VMs"

if [[ ${#failed_vms[@]} -gt 0 ]]; then
  echo "❌ Failed VMs: ${failed_vms[*]}"
fi

echo ""
echo "🚀 Start all VMs:"
for vm_name in "${vm_names[@]}"; do
  if [[ ! " ${failed_vms[*]} " =~ " $vm_name " ]]; then
    echo "   ./scripts/start-vm.sh $vm_name &"
  fi
done

echo ""
echo "📱 Connect to console:"
echo "   ./scripts/vm-manager.sh console <vm-name>"