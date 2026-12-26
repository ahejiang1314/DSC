# NetSec Toolkit Pro 3.0.0

A single-file terminal panel for Termux, Kali NetHunter/Kali and Debian-family Linux. It provides private-LAN IPv4 reconnaissance, basic HTTP/TLS inspection, and read-only local audits.

## Install / run

```bash
chmod +x show.sh
./show.sh
```

On first launch it checks for `nmap`, `curl`, and `openssl`, then attempts to install missing base dependencies using `pkg` (Termux) or `apt-get` (Debian/Kali). Package upgrades and Git fast-forward script updates are available from menu item 10.

Default output: `/storage/emulated/0/NetSecToolkitPro/output` when Android shared storage is writable; otherwise `~/NetSecToolkitPro/output`.

## Notes

- The scanner deliberately accepts only private/loopback/link-local IPv4 targets (RFC1918, 127.0.0.1, 169.254.0.0/16).
- The SOCKS5 field is status-only and checks a local `127.0.0.1` listener. It is not used for scan routing or pivoting.
- Root detection distinguishes a UID 0 shell inside Kali/proot from Android device root.
- Audits are read-only. No process killing, file deletion, credential attacks, exploit execution, reverse shell, or traffic forwarding is included.
- Keep testing within systems you own or are explicitly authorized to assess.

## License

MIT. See `LICENSE`.
