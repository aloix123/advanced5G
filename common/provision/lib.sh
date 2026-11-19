# common/provision/lib.sh -- helpers sourced by the provisioning scripts (run as root in a VM)
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt_install() { apt-get update -qq && apt-get install -y -qq --no-install-recommends "$@"; }
install_yq() {
  [ -x /usr/local/bin/yq ] || { curl -fsSL -o /usr/local/bin/yq \
    "https://github.com/mikefarah/yq/releases/latest/download/yq_linux_$(dpkg --print-architecture)"
    chmod +x /usr/local/bin/yq; }
}
add_open5gs_ppa() {
  apt_install software-properties-common gnupg curl ca-certificates
  add-apt-repository -y ppa:open5gs/latest
}
