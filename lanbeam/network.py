"""LAN network interface discovery and port selection utilities."""

from __future__ import annotations

import ipaddress
import socket
import subprocess
import sys
from dataclasses import dataclass


@dataclass(frozen=True)
class NetworkAddress:
    ip: str
    interface: str
    is_primary: bool = False

    def to_dict(self) -> dict[str, object]:
        return {
            "ip": self.ip,
            "interface": self.interface,
            "is_primary": self.is_primary,
        }


def _is_usable_lan_ipv4(ip_str: str) -> bool:
    try:
        ip = ipaddress.IPv4Address(ip_str)
    except ValueError:
        return False
    return not (ip.is_loopback or ip.is_link_local or ip.is_unspecified or ip.is_multicast)


def get_primary_lan_ip() -> str:
    """Determine the preferred outbound LAN IPv4 address without sending packets."""
    candidates = [("192.168.1.1", 80), ("10.255.255.255", 1), ("8.8.8.8", 80)]
    for target_host, target_port in candidates:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            sock.connect((target_host, target_port))
            ip = sock.getsockname()[0]
            if _is_usable_lan_ipv4(ip):
                return ip
        except OSError:
            continue
        finally:
            sock.close()

    # Fallback via hostname resolution
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = str(info[4][0])
            if _is_usable_lan_ipv4(ip):
                return ip
    except OSError:
        pass

    return "127.0.0.1"


def _discover_unix_interfaces() -> list[tuple[str, str]]:
    """Discover IPv4 interface/address pairs using standard OS utilities."""
    results: list[tuple[str, str]] = []
    commands = (
        ["ip", "-o", "-4", "addr", "show", "scope", "global"],
        ["ifconfig"],
    )
    for cmd in commands:
        try:
            proc = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=2,
                check=False,
            )
        except OSError:
            continue
        if proc.returncode != 0 or not proc.stdout:
            continue

        if cmd[0] == "ip":
            for line in proc.stdout.splitlines():
                parts = line.split()
                if len(parts) >= 4 and parts[2] == "inet":
                    iface = parts[1]
                    ip = parts[3].split("/")[0]
                    if _is_usable_lan_ipv4(ip):
                        results.append((iface, ip))
            if results:
                return results
        else:
            current_iface = "net"
            for line in proc.stdout.splitlines():
                if line and not line[0].isspace() and ":" in line:
                    current_iface = line.split(":", 1)[0].strip()
                stripped = line.strip()
                if stripped.startswith("inet "):
                    tokens = stripped.split()
                    if len(tokens) >= 2:
                        ip = tokens[1].replace("addr:", "")
                        if _is_usable_lan_ipv4(ip):
                            results.append((current_iface, ip))
            if results:
                return results
    return results


_IPV4_RE_PAT = None


def parse_windows_ipconfig(output: str) -> list[tuple[str, str]]:
    """Parse `ipconfig` text into (adapter_name, ipv4_address) pairs."""
    import re

    ipv4_re = re.compile(r"\b(\d{1,3}(?:\.\d{1,3}){3})\b")
    results: list[tuple[str, str]] = []
    current_adapter = "LAN"

    for raw_line in output.splitlines():
        line = raw_line.rstrip()
        if not line:
            continue
        # Adapter headers start at column 0 and end with ':' (e.g. "Wireless LAN adapter Wi-Fi:")
        if not raw_line[0].isspace() and line.endswith(":"):
            header = line[:-1].strip()
            for prefix in (
                "Wireless LAN adapter ",
                "Ethernet adapter ",
                "Unknown adapter ",
                "Tunnel adapter ",
            ):
                if header.startswith(prefix):
                    header = header[len(prefix) :].strip()
                    break
            current_adapter = header or "LAN"
            continue

        lower = line.lower()
        # Match IPv4 Address lines (ignore Subnet Mask / Default Gateway / DNS)
        if ("ipv4" in lower or "ip address" in lower) and ":" in line:
            value_part = line.split(":", 1)[1]
            m = ipv4_re.search(value_part)
            if m and _is_usable_lan_ipv4(m.group(1)):
                results.append((current_adapter, m.group(1)))

    return results


def _discover_windows_interfaces() -> list[tuple[str, str]]:
    try:
        kwargs: dict[str, object] = {
            "capture_output": True,
            "text": True,
            "timeout": 2,
            "check": False,
        }
        if hasattr(subprocess, "CREATE_NO_WINDOW"):
            kwargs["creationflags"] = subprocess.CREATE_NO_WINDOW  # type: ignore[attr-defined]
        proc = subprocess.run(["ipconfig"], **kwargs)  # type: ignore[arg-type]
        if proc.returncode == 0 and proc.stdout:
            parsed = parse_windows_ipconfig(proc.stdout)
            if parsed:
                return parsed
    except OSError:
        pass

    results: list[tuple[str, str]] = []
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = str(info[4][0])
            if _is_usable_lan_ipv4(ip):
                results.append(("LAN", ip))
    except OSError:
        pass
    return results


def _interface_priority(iface: str, ip: str, primary_ip: str) -> tuple[int, int, int, str]:
    """Rank real Wi-Fi/Ethernet adapters above WSL, Hyper-V, VMware, VirtualBox, Docker, and VPNs."""
    lower = iface.lower()
    virtual_keywords = (
        "docker", "br-", "veth", "virbr", "vmnet", "vmware", "vbox", "virtualbox",
        "vethernet", "wsl", "hyper-v", "tailscale", "zerotier", "radmin", "hamachi",
        "wireguard", "wg", "tun", "utun", "tap", "bluetooth", "loopback", "npcap",
    )
    is_virtual = 1 if any(kw in lower for kw in virtual_keywords) else 0
    is_primary = 0 if (ip == primary_ip and not is_virtual) else 1
    is_wifi_or_eth = 0 if any(k in lower for k in ("wi-fi", "wifi", "wlan", "en0", "eth", "ethernet", "wlp")) else 1
    return (is_virtual, is_primary, is_wifi_or_eth, ip)


def list_lan_addresses() -> list[NetworkAddress]:
    """Return a deduplicated, prioritized list of usable LAN IPv4 addresses."""
    primary_ip = get_primary_lan_ip()
    raw = _discover_windows_interfaces() if sys.platform.startswith("win") else _discover_unix_interfaces()

    seen: dict[str, str] = {}
    for iface, ip in raw:
        if ip not in seen:
            seen[ip] = iface

    if primary_ip not in seen:
        seen[primary_ip] = "LAN" if primary_ip != "127.0.0.1" else "loopback"

    ordered = sorted(seen.items(), key=lambda item: _interface_priority(item[1], item[0], primary_ip))
    return [
        NetworkAddress(ip=ip, interface=iface, is_primary=(ip == primary_ip))
        for ip, iface in ordered
    ]


def find_available_port(preferred_port: int = 8765, host: str = "0.0.0.0") -> int:
    """Return `preferred_port` if free, otherwise pick a nearby or ephemeral open port."""
    for port in (preferred_port, *range(preferred_port + 1, preferred_port + 25), 0):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                sock.bind((host, port))
                return int(sock.getsockname()[1])
            except OSError:
                continue
    raise RuntimeError("Could not bind any local TCP port for LanBeam")


def get_host_display_name() -> str:
    """Return a clean device name for the host computer."""
    name = socket.gethostname().strip()
    if name.endswith(".local"):
        name = name[:-6]
    return name or "My Computer"
