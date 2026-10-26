#!/bin/bash

set -e

# Detect distribution and release
. /etc/os-release
DISTRO=$ID
RELEASE=${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}

# Fallback extraction if variables are missing
if [[ -z "$DISTRO" ]]; then
	DISTRO=$(grep '^ID=' /etc/os-release | cut -d= -f2 | tr -d '"')
fi
if [[ -z "$RELEASE" ]]; then
	RELEASE=$(grep -E '^(VERSION_CODENAME|UBUNTU_CODENAME)=' /etc/os-release | head -n1 | cut -d= -f2 | tr -d '"')
fi

if [[ -z "$DISTRO" || -z "$RELEASE" ]]; then
	echo "[ERROR] Could not determine distribution and release from /etc/os-release." >&2
	exit 1
fi

echo "[INFO] Updating system..."
sudo apt update -y
# Uncomment the next line if you want a full upgrade
# sudo apt dist-upgrade -y

echo "[INFO] Installing prerequisites..."
sudo apt install -y apt-transport-https ca-certificates curl gnupg-agent

echo "[INFO] Adding Docker GPG key..."
curl -fsSL https://download.docker.com/linux/$DISTRO/gpg | sudo gpg --dearmor -o /usr/share/keyrings/docker.gpg

echo "[INFO] Adding Docker repository..."
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/docker.gpg] \
https://download.docker.com/linux/$DISTRO $RELEASE stable" | \
sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

echo "[INFO] Installing Docker packages..."
sudo apt update -y
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin

echo "[INFO] Restarting Docker service..."
sudo systemctl restart docker
sudo systemctl enable docker

echo "[INFO] Docker installation complete!"
docker --version
docker compose version || true
