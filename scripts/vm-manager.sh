#!/bin/bash
# VM management utility script

set -o errexit -o pipefail -o nounset

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$script_dir/vm-helpers.sh"

usage() {
  cat << EOF
VM Manager - Manage Propolis VMs

Usage: $0 <command> [args...]

Commands:
  deploy <config.yaml>     Deploy VMs from configuration file
  start <vm-name>          Start a VM
  console <vm-name>        Connect to VM console
  cleanup <vm-name>        Remove VM and associated resources
  list                     List configured VMs
  status                   Show VM and VNIC status

Examples:
  $0 deploy my-vms.yaml
  $0 start web01
  $0 console web01
  $0 cleanup web01
  $0 list
  $0 status

Dependencies:
  - yq (for YAML parsing): go install github.com/mikefarah/yq/v4@latest
  - Linux system for genisoimage (cloud-init ISO creation)
EOF
}

check_dependencies() {
  local missing=()
  
  if ! command -v yq >/dev/null 2>&1; then
    missing+=("yq")
  fi
  
  if [[ ${#missing[@]} -gt 0 ]]; then
    echo "Missing dependencies: ${missing[*]}" >&2
    echo "Run with --help for installation instructions" >&2
    exit 1
  fi
}

list_vms() {
  echo "📋 Configured VMs:"
  if [[ -d "$project_root/configs" ]]; then
    for config in "$project_root/configs"/*.toml; do
      if [[ -f "$config" ]]; then
        local vm_name=$(basename "$config" .toml)
        echo "  • $vm_name"
      fi
    done
  else
    echo "  No VMs configured yet"
  fi
}

show_status() {
  echo "🖥️  VM Status:"
  list_vms
  
  echo ""
  echo "🔗 VNIC Status:"
  if command -v dladm >/dev/null 2>&1; then
    dladm show-vnic | grep -E "^(LINK|vnic_)" || echo "  No VNICs found"
  else
    echo "  dladm not available"
  fi
  
  echo ""
  echo "💾 ZFS Volumes:"
  if command -v zfs >/dev/null 2>&1; then
    zfs list -t volume | grep -E "($dataset/img/)" || echo "  No VM volumes found"
  else
    echo "  zfs not available"
  fi
}

main() {
  if [[ $# -eq 0 ]]; then
    usage
    exit 1
  fi
  
  case "$1" in
    deploy)
      if [[ $# -ne 2 ]]; then
        echo "Usage: $0 deploy <config.yaml>" >&2
        exit 1
      fi
      check_dependencies
      "$script_dir/deploy-vms.sh" "$2"
      ;;
    
    start)
      if [[ $# -ne 2 ]]; then
        echo "Usage: $0 start <vm-name>" >&2
        exit 1
      fi
      start_vm "$2"
      ;;
    
    console)
      if [[ $# -ne 2 ]]; then
        echo "Usage: $0 console <vm-name>" >&2
        exit 1
      fi
      connect_console "$2"
      ;;
    
    cleanup)
      if [[ $# -ne 2 ]]; then
        echo "Usage: $0 cleanup <vm-name>" >&2
        exit 1
      fi
      cleanup_vm "$2"
      ;;
    
    list)
      list_vms
      ;;
    
    status)
      show_status
      ;;
    
    --help|-h)
      usage
      ;;
    
    *)
      echo "Unknown command: $1" >&2
      echo "Run '$0 --help' for usage information" >&2
      exit 1
      ;;
  esac
}

main "$@"