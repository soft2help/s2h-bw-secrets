FROM node:20-alpine

# Pinned on purpose. 2025.1.0 is the last build where headless API-key login plus
# master-password unlock can read and write the vault. Newer builds returned a
# valid session and then failed with "Vault is locked" or a decryption error;
# older ones were rejected by the server. Test before bumping.
RUN npm install -g @bitwarden/cli@2025.1.0 \
    && apk add --no-cache jq \
    && rm -rf /root/.npm /tmp/*

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

# Runs as the calling user (see bw-secrets.sh), so the CLI needs a writable HOME.
ENV HOME=/tmp
WORKDIR /work
ENTRYPOINT ["entrypoint.sh"]
