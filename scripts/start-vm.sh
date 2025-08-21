#!/bin/bash
set -o errexit -o pipefail -o nounset

if [[ $# -ne 1 ]]; then
  echo "usage: start-vm.sh <vm-name>" >&2
  exit 1
fi

vm_name="$1"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(dirname "$script_dir")"

config_file="$project_root/configs/$vm_name.toml"
vm_dir="$project_root/vm-instances/$vm_name"

if [[ ! -f "$config_file" ]]; then
  echo "Error: Config file not found: $config_file" >&2
  exit 1
fi

if [[ ! -d "$vm_dir" ]]; then
  echo "Error: VM directory not found: $vm_dir" >&2
  echo "Creating VM directory..." >&2
  mkdir -p "$vm_dir"
fi

echo "🚀 Starting VM: $vm_name"
echo "   Config: $config_file"
echo "   Working directory: $vm_dir"
echo "   Console socket will be: $vm_dir/ttya"

cd "$vm_dir"
pfexec "$project_root/bin/propolis-standalone" "$config_file"