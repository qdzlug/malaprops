#!/bin/bash
set -o errexit -o pipefail -o nounset

# Multi-VM deployment script
# Usage: ./deploy-vms.sh config.yaml

if [[ $# -ne 1 ]]; then
  echo "usage: deploy-vms.sh <config-file>" >&2
  exit 1
fi

config_file="$1"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(dirname "$script_dir")"

# Source helper functions
source "$script_dir/vm-helpers.sh"

echo "🚀 Starting multi-VM deployment from $config_file"

# Parse YAML config (requires yq tool)
if ! command -v yq >/dev/null 2>&1; then
  echo "Error: yq is required for parsing YAML config" >&2
  echo "Install with: go install github.com/mikefarah/yq/v4@latest" >&2
  exit 1
fi

# Get VM count
vm_count=$(yq '.vms | length' "$config_file")
echo "📋 Found $vm_count VMs to deploy"

# Process each VM
for ((i=0; i<vm_count; i++)); do
  echo "🔧 Processing VM $((i+1))/$vm_count"
  
  # Extract VM config
  vm_name=$(yq ".vms[$i].name" "$config_file")
  image_path=$(yq ".vms[$i].image" "$config_file")
  cpu_count=$(yq ".vms[$i].cpu // 4" "$config_file")
  memory_mb=$(yq ".vms[$i].memory // 4096" "$config_file")
  vnic_name=$(yq ".vms[$i].vnic // \"vnic_${vm_name}\"" "$config_file")
  physical_nic=$(yq ".vms[$i].physical_nic // \"e1000g0\"" "$config_file")
  
  echo "  📝 VM: $vm_name (${cpu_count}c/${memory_mb}MB)"
  echo "  💾 Image: $image_path"
  echo "  🌐 VNIC: $vnic_name -> $physical_nic"
  
  # Create VNIC if it doesn't exist
  create_vnic "$vnic_name" "$physical_nic"
  
  # Import image to ZFS
  echo "  📦 Importing image to ZFS..."
  "$script_dir/import-raw-img.sh" "$image_path" "$vm_name"
  
  # Generate cloud-init
  echo "  ☁️  Generating cloud-init..."
  generate_cloud_init "$vm_name" "$config_file" "$i"
  
  # Generate Propolis config
  echo "  ⚙️  Generating Propolis config..."
  generate_propolis_config "$vm_name" "$cpu_count" "$memory_mb" "$vnic_name"
  
  echo "  ✅ VM $vm_name ready"
done

echo "🎉 All VMs deployed successfully!"
echo ""
echo "To start a VM:"
echo "  pfexec ./bin/propolis-standalone configs/<vm-name>.toml"
echo ""
echo "To connect to console:"
echo "  socat -,raw,echo=0,icanon=0 UNIX-CONNECT:\$PWD/propolis-<vm-name>/ttya"