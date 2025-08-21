#!/bin/bash
set -o errexit -o pipefail -o nounset

# Interactive cloud-init generator for propolis NoCloud format

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(dirname "$script_dir")"

echo "🌤️  Cloud-Init Configuration Generator"
echo "====================================="
echo ""

# Get VM name
while true; do
  read -p "VM name to configure: " vm_name
  if [[ -n "$vm_name" ]]; then
    break
  fi
  echo "VM name cannot be empty"
done

config_file="$project_root/configs/$vm_name.toml"
if [[ ! -f "$config_file" ]]; then
  echo "Error: VM config not found: $config_file"
  exit 1
fi

echo ""
echo "Configuring cloud-init for VM: $vm_name"
echo ""

# Get username
read -p "Username to create [ubuntu]: " username
username=${username:-ubuntu}

# Get password
while true; do
  echo ""
  echo "Choose password method:"
  echo "1) Enter plaintext password (will be hashed)"
  echo "2) Disable password login (SSH key only)"
  read -p "Choice [1]: " pass_choice
  pass_choice=${pass_choice:-1}
  
  if [[ "$pass_choice" == "1" ]]; then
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
    
    # Generate password hash using openssl
    if command -v openssl >/dev/null 2>&1; then
      hashed_password=$(openssl passwd -6 "$password")
      password_config="hashed_passwd: '$hashed_password'"
      lock_passwd="false"
    else
      echo "Warning: openssl not found, using plaintext password (less secure)"
      password_config="passwd: '$password'"
      lock_passwd="false"
    fi
    break
  elif [[ "$pass_choice" == "2" ]]; then
    password_config=""
    lock_passwd="true"
    break
  else
    echo "Invalid choice"
  fi
done

# Get SSH key
echo ""
while true; do
  read -p "SSH public key (required): " ssh_key
  if [[ -n "$ssh_key" ]]; then
    break
  fi
  echo "SSH key is required for access"
done

# Get hostname
read -p "Hostname [$vm_name]: " hostname
hostname=${hostname:-$vm_name}

# Get packages to install
echo ""
echo "Enter packages to install (space-separated, or press Enter for defaults):"
read -p "Packages [curl wget vim htop]: " packages
packages=${packages:-"curl wget vim htop"}

# Ask about updates
echo ""
read -p "Update all packages on first boot? [Y/n]: " update_packages
update_packages=${update_packages:-Y}

# Generate user-data
echo ""
echo "Generating cloud-init configuration..."

user_data=$(cat << EOF
#cloud-config
users:
  - name: $username
    ssh_authorized_keys:
      - $ssh_key
    sudo: 'ALL=(ALL) NOPASSWD:ALL'
    lock_passwd: $lock_passwd
    shell: /bin/bash
EOF
)

if [[ -n "$password_config" ]]; then
  user_data="$user_data
    $password_config"
fi

user_data="$user_data

hostname: $hostname

packages:"

for pkg in $packages; do
  user_data="$user_data
  - $pkg"
done

if [[ "$update_packages" =~ ^[Yy] ]]; then
  user_data="$user_data

package_update: true
package_upgrade: true"
fi

user_data="$user_data

# Enable SSH
ssh_pwauth: $([ "$lock_passwd" == "true" ] && echo "false" || echo "true")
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

final_message: 'System $hostname setup complete. SSH is available.'
"

# Generate meta-data
meta_data="instance-id: $(uuidgen || echo "iid-$vm_name")
local-hostname: $hostname"

# Create cloud-init directory
cloud_init_dir="$project_root/cloud-init/$vm_name"
mkdir -p "$cloud_init_dir"

# Write files
echo "$user_data" > "$cloud_init_dir/user-data"
echo "$meta_data" > "$cloud_init_dir/meta-data"

echo ""
echo "✅ Cloud-init configuration created:"
echo "   📁 Directory: $cloud_init_dir"
echo "   📄 user-data: $cloud_init_dir/user-data"
echo "   📄 meta-data: $cloud_init_dir/meta-data"
echo ""

# Update VM config to include cloud-init
echo "Updating VM configuration to include cloud-init..."

# Backup original config
cp "$config_file" "$config_file.backup"

# Create updated config with cloud-init
cat > "$config_file" << EOF
[main]
name = "$vm_name"
cpus = 4
memory = 16384
bootrom = "$project_root/images/OVMF_CODE.fd"

[block_dev.disk0]
type = "file"
path = "/dev/zvol/rdsk/rpool/instances/img/$vm_name"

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
vnic = "vnic$(echo $vm_name | sed 's/nova0*//')"
pci-path = "0.6.0"
EOF

echo ""
echo "✅ VM configuration updated: $config_file"
echo "   💾 Backup saved: $config_file.backup"
echo ""
echo "🚀 Ready to test! Run:"
echo "   ./scripts/start-vm.sh $vm_name"
echo ""
echo "📱 Connect to console:"
echo "   ./scripts/vm-manager.sh console $vm_name"
echo ""
echo "🔑 SSH access will be available after boot completes"