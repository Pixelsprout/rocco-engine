# The web shot image: headless Chrome with WebGPU on Mesa's lavapipe, as on
# the CI web runner. scripts/linux/web-shot.sh builds and runs it. It runs a
# page that the host has built, so it needs no Odin or emsdk. Roc runs the
# screenshot, with its Relay and static server (roc scripts/tools.roc screenshot).
FROM ubuntu:24.04

# web-shot.sh passes the pin from scripts/linux/Dockerfile.
ARG ROC_RELEASE

RUN DEBIAN_FRONTEND=noninteractive apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates curl mesa-vulkan-drivers libvulkan1 && \
    curl -fsSL -o /tmp/chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends /tmp/chrome.deb && \
    rm -rf /tmp/chrome.deb /var/lib/apt/lists/*

RUN mkdir -p /opt/roc && curl -fsSL \
        "https://github.com/roc-lang/roc/releases/download/${ROC_RELEASE}/roc-linux_x86_64-${ROC_RELEASE}.tar.gz" \
    | tar xz -C /opt/roc --strip-components=1

ENV PATH="/opt/roc:${PATH}"

WORKDIR /work
