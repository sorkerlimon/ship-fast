# Ansible (bonus)

Light host hardening + install of `scripts/system_health.sh` on a 5-minute systemd timer.

```bash
# From repo root (requires Ansible)
cp ansible/inventory.example.ini ansible/inventory.ini   # edit IP / key
ansible-playbook -i ansible/inventory.ini ansible/playbook.yml
```

Optional webhook on the host:

```bash
sudo systemctl edit ship-fast-health.service
# [Service]
# Environment=HEALTH_WEBHOOK_URL=https://hooks.slack.com/services/...
```

`inventory.ini` is gitignored — do not commit hosts or key paths with secrets.
