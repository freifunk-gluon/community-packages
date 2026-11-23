-- Test of the IPv4 filter for DHCPv4 option 42 in parker/dhcp.lua.
-- Run: lua5.1 tests/dhcp-test.lua (from the package directory).

package.path = "luasrc/usr/share/lua/?.lua;" .. package.path
local dhcp = require("parker.dhcp")

local failed = 0
local function check(name, got, want)
	local ok = got == want
	print((ok and "PASS " or "FAIL ") .. name .. (ok and "" or (": got " .. tostring(got))))
	if not ok then failed = failed + 1 end
end

check("address", dhcp.is_ipv4("10.1.2.3"), true)
check("zero octet", dhcp.is_ipv4("10.0.0.0"), true)
check("leading zero", dhcp.is_ipv4("010.1.2.3"), false)
check("octet > 255", dhcp.is_ipv4("256.1.2.3"), false)
check("hostname", dhcp.is_ipv4("ntp.example.org"), false)
check("IPv6", dhcp.is_ipv4("2001:db8::123"), false)

local list = dhcp.ipv4_addresses({ "ntp.example.org", "192.0.2.1", "2001:db8::1", "192.0.2.2" })
check("filter keeps order", table.concat(list, ","), "192.0.2.1,192.0.2.2")

os.exit(failed == 0 and 0 or 1)
