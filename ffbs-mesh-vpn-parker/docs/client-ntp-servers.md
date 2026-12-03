NTP servers for clients
=======================

The optional `site.conf` key `parker.client_ntp_servers4` lists the NTP
servers announced to clients via DHCPv4 option 42:

```lua
parker = {
        -- ...
        client_ntp_servers4 = { "198.51.100.123" },
},
```

Option 42 carries IPv4 addresses only. Hostnames and IPv6 addresses
cannot be used here. This is different from `ntp_servers`, which
configures the clock of the node itself.

When the key is unset or empty, the first entry of `ntp_servers` is passed
on to clients if it is an IPv4 address. A hostname or an IPv6 address is
not passed on, because dnsmasq does not start with one in option 42; the
node then sends no option 42.
