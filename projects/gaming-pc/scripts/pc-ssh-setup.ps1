# Run ONCE on the PC in an admin PowerShell. Lets the server (and only the server) SSH in with Hermes's key.
Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
Set-Service sshd -StartupType Automatic; Start-Service sshd
New-NetFirewallRule -Name sshd-lan -DisplayName "OpenSSH (LAN only)" -Protocol TCP -LocalPort 22 -Action Allow -RemoteAddress 192.168.1.211
# Alan's account is an administrator, so the key goes in the administrators file:
Set-Content -Path C:\ProgramData\ssh\administrators_authorized_keys -Value 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOOo0o8UY0rseT2Q6zFeZrGkFe0S2LZXldYnbVPx4Y2h hermes@excessum -> gaming PC (192.168.1.207)'
icacls C:\ProgramData\ssh\administrators_authorized_keys /inheritance:r /grant "Administrators:F" /grant "SYSTEM:F"
