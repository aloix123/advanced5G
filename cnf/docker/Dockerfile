# One image with all Open5GS 5GC NFs from the same PPA as the VNF scenario (S1).
# Per-NF images for the disk-footprint experiment: --build-arg PACKAGES=open5gs-amf
FROM ubuntu:22.04
ARG DEBIAN_FRONTEND=noninteractive
ARG PACKAGES="open5gs-nrf open5gs-scp open5gs-amf open5gs-smf open5gs-upf open5gs-ausf \
              open5gs-udm open5gs-udr open5gs-pcf open5gs-nssf open5gs-bsf"
# Stop package scripts from trying to start services during the build
RUN printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d && chmod +x /usr/sbin/policy-rc.d
RUN apt-get update \
 && apt-get install -y --no-install-recommends software-properties-common gnupg ca-certificates \
      iproute2 iptables iputils-ping curl \
 && add-apt-repository -y ppa:open5gs/latest \
 && apt-get update \
 && apt-get install -y --no-install-recommends $PACKAGES \
 && rm -rf /var/lib/apt/lists/*
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
