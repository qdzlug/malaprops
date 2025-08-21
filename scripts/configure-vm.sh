#!/bin/bash
set -o errexit -o pipefail -o nounset

# Complete VM configuration script - handles TOML config AND cloud-init

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(dirname "$script_dir")"

echo "🖥️  Complete VM Configuration Wizard"
echo "=================================="
echo ""

# Get VM name
while true; do
  read -p "VM name: " vm_name
  if [[ -n "$vm_name" && "$vm_name" =~ ^[a-zA-Z0-9_-]+$ ]]; then
    break
  fi
  echo "VM name must be non-empty and contain only letters, numbers, underscore, or dash"
done

echo ""
echo "Configuring VM: $vm_name"
echo ""

# === VM HARDWARE CONFIGURATION ===
echo "📊 Hardware Configuration"
echo "========================"

# CPU count
while true; do
  read -p "Number of vCPUs [4]: " vcpus
  vcpus=${vcpus:-4}
  if [[ "$vcpus" =~ ^[0-9]+$ && "$vcpus" -gt 0 && "$vcpus" -le 32 ]]; then
    break
  fi
  echo "Please enter a number between 1 and 32"
done

# Memory
while true; do
  read -p "Memory in GB [16]: " memory_gb
  memory_gb=${memory_gb:-16}
  if [[ "$memory_gb" =~ ^[0-9]+$ && "$memory_gb" -gt 0 && "$memory_gb" -le 128 ]]; then
    memory_mb=$((memory_gb * 1024))
    break
  fi
  echo "Please enter a number between 1 and 128 GB"
done

# === NETWORK CONFIGURATION ===
echo ""
echo "🌐 Network Configuration"
echo "======================="

# Show available physical interfaces
echo "Available physical interfaces:"
dladm show-phys | grep -v "^LINK" | awk '{print "  - " $1}'

read -p "Physical interface [e1000g0]: " physical_nic
physical_nic=${physical_nic:-e1000g0}

# VNIC name
read -p "VNIC name [$vm_name-vnic]: " vnic_name
vnic_name=${vnic_name:-"$vm_name-vnic"}

# Check if VNIC already exists
if dladm show-vnic "$vnic_name" >/dev/null 2>&1; then
  echo "⚠️  VNIC $vnic_name already exists"
  read -p "Use existing VNIC? [Y/n]: " use_existing
  if [[ ! "$use_existing" =~ ^[Nn] ]]; then
    echo "Using existing VNIC: $vnic_name"
  else
    while true; do
      read -p "Enter different VNIC name: " vnic_name
      if ! dladm show-vnic "$vnic_name" >/dev/null 2>&1; then
        break
      fi
      echo "VNIC $vnic_name already exists"
    done
  fi
fi

# === STORAGE CONFIGURATION ===
echo ""
echo "💾 Storage Configuration"
echo "======================"

# Check if ZFS volume exists
dataset="${FALCON_DATASET:-rpool/instances}"
zfs_path="$dataset/img/$vm_name"

if zfs list "$zfs_path" >/dev/null 2>&1; then
  echo "✅ ZFS volume already exists: $zfs_path"
  read -p "Use existing volume? [Y/n]: " use_existing_zfs
  if [[ "$use_existing_zfs" =~ ^[Nn] ]]; then
    echo "❌ Cannot continue without storage. Please choose a different VM name or use existing volume."
    exit 1
  fi
else
  echo "❓ ZFS volume does not exist: $zfs_path"
  echo ""
  echo "Available options:"
  echo "1) Import from raw image file"
  echo "2) Clone from existing VM volume"
  
  read -p "Choose option [1]: " storage_option
  storage_option=${storage_option:-1}
  
  case "$storage_option" in
    1)
      echo ""
      echo "Available images:"
      find "$project_root/images" -name "*.raw" -printf "  - %f\n" 2>/dev/null || echo "  (no .raw files found in images/)"
      read -p "Image file path: " image_path
      if [[ ! -f "$image_path" ]]; then
        echo "❌ Image file not found: $image_path"
        exit 1
      fi
      ;;
    2)
      echo ""
      echo "Available VM volumes to clone:"
      zfs list -H -t volume | grep "$dataset/img/" | awk '{print "  - " $1}' | sed "s|$dataset/img/||"
      read -p "Source VM name to clone: " source_vm
      source_zfs="$dataset/img/$source_vm"
      if ! zfs list "$source_zfs" >/dev/null 2>&1; then
        echo "❌ Source VM volume not found: $source_zfs"
        exit 1
      fi
      # Check for base snapshot
      if ! zfs list "$source_zfs@base" >/dev/null 2>&1; then
        echo "❌ Source VM does not have @base snapshot required for cloning"
        exit 1
      fi
      ;;
    *)
      echo "❌ Invalid option"
      exit 1
      ;;
  esac
fi

# === CLOUD-INIT CONFIGURATION ===
echo ""
echo "🌤️  Cloud-Init Configuration"
echo "============================"

read -p "Configure cloud-init? [Y/n]: " configure_cloudinit
configure_cloudinit=${configure_cloudinit:-Y}

if [[ "$configure_cloudinit" =~ ^[Yy] ]]; then
  # Username
  read -p "Username to create [ubuntu]: " username
  username=${username:-ubuntu}

  # Password
  echo ""
  echo "Password options:"
  echo "1) Set password (will be hashed)"
  echo "2) SSH key only (no password login)"
  read -p "Choose [1]: " pass_option
  pass_option=${pass_option:-1}
  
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
    
    # Generate password hash
    if command -v openssl >/dev/null 2>&1; then
      hashed_password=$(openssl passwd -6 "$password")
      password_config="hashed_passwd: '$hashed_password'"
      lock_passwd="false"
      ssh_pwauth="true"
    else
      echo "Warning: openssl not found, using plaintext password (less secure)"
      password_config="passwd: '$password'"
      lock_passwd="false"
      ssh_pwauth="true"
    fi
  else
    password_config=""
    lock_passwd="true"
    ssh_pwauth="false"
  fi

  # SSH key
  echo ""
  while true; do
    read -p "SSH public key (required): " ssh_key
    if [[ -n "$ssh_key" && "$ssh_key" =~ ^(ssh-|ecdsa-|ssh-dss) ]]; then
      break
    fi
    echo "Please enter a valid SSH public key (starts with ssh-, ecdsa-, or ssh-dss)"
  done

  # Hostname
  read -p "Hostname [$vm_name]: " hostname
  hostname=${hostname:-$vm_name}

  # Packages
  echo ""
  echo "Package installation:"
  read -p "Install basic packages (curl, wget, vim, htop)? [Y/n]: " install_basic
  install_basic=${install_basic:-Y}
  
  if [[ "$install_basic" =~ ^[Yy] ]]; then
    read -p "Additional packages (space-separated): " additional_packages
    if [[ -n "$additional_packages" ]]; then
      packages="curl wget vim htop $additional_packages"
    else
      packages="curl wget vim htop"
    fi
  else
    read -p "Packages to install (space-separated): " packages
  fi

  # Updates
  read -p "Update packages on first boot? [Y/n]: " update_packages
  update_packages=${update_packages:-Y}
else
  echo "Skipping cloud-init configuration"
fi

# === SUMMARY ===
echo ""
echo "📋 Configuration Summary"
echo "======================="
echo "VM Name: $vm_name"
echo "vCPUs: $vcpus"
echo "Memory: ${memory_gb}GB"
echo "VNIC: $vnic_name -> $physical_nic"
if [[ "$configure_cloudinit" =~ ^[Yy] ]]; then
  echo "User: $username"
  echo "Hostname: $hostname"
  echo "Packages: $packages"
fi
echo ""

read -p "Create this VM configuration? [Y/n]: " confirm
if [[ "$confirm" =~ ^[Nn] ]]; then
  echo "Configuration cancelled"
  exit 0
fi

# === IMPLEMENTATION ===
echo ""
echo "🔧 Creating VM configuration..."

# 1. Create VNIC if needed
if ! dladm show-vnic "$vnic_name" >/dev/null 2>&1; then
  echo "🔗 Creating VNIC: $vnic_name"
  if ! pfexec dladm create-vnic -l "$physical_nic" "$vnic_name"; then
    echo "❌ Failed to create VNIC"
    exit 1
  fi
else
  echo "✅ Using existing VNIC: $vnic_name"
fi

# 2. Create storage
if ! zfs list "$zfs_path" >/dev/null 2>&1; then
  case "$storage_option" in
    1)
      echo "📦 Importing image to ZFS..."
      if ! "$script_dir/import-raw-img.sh" "$image_path" "$vm_name"; then
        echo "❌ Failed to import image"
        exit 1
      fi
      ;;
    2)
      echo "📦 Cloning ZFS volume..."
      if ! pfexec zfs clone "$source_zfs@base" "$zfs_path"; then
        echo "❌ Failed to clone volume"
        exit 1
      fi
      ;;
  esac
fi

# 3. Generate VM configuration
config_file="$project_root/configs/$vm_name.toml"
mkdir -p "$project_root/configs"

echo "📄 Generating VM configuration..."

# Backup existing config
if [[ -f "$config_file" ]]; then
  cp "$config_file" "$config_file.backup.$(date +%s)"
fi

# Create TOML configuration
cat > "$config_file" << EOF
[main]
name = "$vm_name"
cpus = $vcpus
memory = $memory_mb
bootrom = "$project_root/images/OVMF_CODE.fd"

[block_dev.disk0]
type = "file"
path = "/dev/zvol/rdsk/$zfs_path"
EOF

# Add cloud-init if configured
if [[ "$configure_cloudinit" =~ ^[Yy] ]]; then
  # Generate cloud-init user-data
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

hostname: $hostname"

  if [[ -n "$packages" ]]; then
    user_data="$user_data

packages:"
    for pkg in $packages; do
      user_data="$user_data
  - $pkg"
    done
  fi

  if [[ "$update_packages" =~ ^[Yy] ]]; then
    user_data="$user_data

package_update: true
package_upgrade: true"
  fi

  user_data="$user_data

# Enable SSH
ssh_pwauth: $ssh_pwauth
disable_root: true

# Set timezone
timezone: UTC

# Run commands on first boot
runcmd:
  - echo 'Cloud-init setup complete for $vm_name' > /var/log/cloud-init-complete.log
  - systemctl enable ssh
  - systemctl start ssh

# Write files
write_files:
  - path: /etc/motd
    content: |
      Welcome to $hostname ($vm_name)
      Configured via cloud-init
    permissions: '0644'

final_message: 'System $hostname setup complete. SSH is available.'"

  # Generate meta-data
  meta_data="instance-id: iid-$vm_name
local-hostname: $hostname"

  # Save cloud-init files
  cloud_init_dir="$project_root/cloud-init/$vm_name"
  mkdir -p "$cloud_init_dir"
  echo "$user_data" > "$cloud_init_dir/user-data"
  echo "$meta_data" > "$cloud_init_dir/meta-data"

  # Add cloud-init to TOML
  cat >> "$config_file" << EOF

[block_dev.cloudinit_be]
type = "cloudinit"

[cloudinit]
user-data = '''$user_data'''
meta-data = '''$meta_data'''
EOF
fi

# Add devices
cat >> "$config_file" << EOF

[dev.disk0]
driver = "pci-nvme"
block_dev = "disk0"
pci-path = "0.5.0"
EOF

if [[ "$configure_cloudinit" =~ ^[Yy] ]]; then
  cat >> "$config_file" << EOF

[dev.cloudinit]
driver = "pci-virtio-block"
pci-path = "0.16.0"
block_dev = "cloudinit_be"
EOF
fi

cat >> "$config_file" << EOF

[dev.net0]
driver = "pci-virtio-viona"
vnic = "$vnic_name"
pci-path = "0.6.0"
EOF

echo ""
echo "✅ VM configuration complete!"
echo ""
echo "📁 Files created:"
echo "   - $config_file"
if [[ "$configure_cloudinit" =~ ^[Yy] ]]; then
  echo "   - $cloud_init_dir/user-data"
  echo "   - $cloud_init_dir/meta-data"
fi
echo ""
echo "🚀 Ready to start VM:"
echo "   ./scripts/start-vm.sh $vm_name"
echo ""
echo "📱 Connect to console:"
echo "   ./scripts/vm-manager.sh console $vm_name"
if [[ "$configure_cloudinit" =~ ^[Yy] ]]; then
  echo ""
  echo "🔑 SSH access will be available after cloud-init completes:"
  echo "   ssh $username@<vm-ip>"
fi