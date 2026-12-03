-- Test of parker.validate: the answer of the config service.
-- Run: lua5.1 tests/validate-test.lua (from the package directory).

package.path = "luasrc/usr/share/lua/?.lua;" .. package.path

local validate = require("parker.validate")

local failed = 0
local function check(name, got, want)
	if got ~= want then
		print("FAIL " .. name .. ": got " .. tostring(got) .. ", want " .. tostring(want))
		failed = failed + 1
	end
end

local KEY = "mNi1Ci3wA2ZkYtQ4pC0b4mU9aZ1x5fQ0uJ3e8l7Vq2s="
local OTHER = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="

check("retry", validate.retry(120), 120)
check("retry missing", validate.retry(nil), 120)
check("retry string", validate.retry("5; reboot"), 120)
check("retry nan", validate.retry(0 / 0), 120)
check("retry inf", validate.retry(math.huge), 120)
check("retry zero", validate.retry(0), 10)
check("retry negative", validate.retry(-5), 10)
check("retry huge", validate.retry(1e9), 3600)
check("retry fraction", validate.retry(30.7), 30)

-- Values.
for _, v in ipairs({ "10.0.0.1", "255.255.255.255" }) do
	check("ipv4 " .. v, validate.is_ipv4(v), true)
end
for _, v in ipairs({ "10.0.0", "10.0.0.256", "10.0.0.1;ls", "1.2.3.4 ", "1111.2.3.4", "", 5 }) do
	check("not ipv4 " .. tostring(v), validate.is_ipv4(v), false)
end
for _, v in ipairs({ "::", "::1", "fe80::1", "2001:db8::1", "2001:db8:0:0:0:0:0:1", "2001:db8::" }) do
	check("ipv6 " .. v, validate.is_ipv6(v), true)
end
for _, v in ipairs({ "", ":", ":::", "1::2::3", "2001:db8:0:0:0:0:0:0:1", "12345::1", "::1;ls", "fe80::1%eth0",
	"1:2:3:4:5:6:7", "1:2:3:4:5:6:7:8::", ":1:2:3:4:5:6:7", "2001:db8::1/64" }) do
	check("not ipv6 " .. v, validate.is_ipv6(v), false)
end
check("cidr6", validate.is_cidr6("2001:db8:1:2::/64"), true)
check("cidr6 len", validate.is_cidr6("2001:db8::/129"), false)
check("cidr6 no len", validate.is_cidr6("2001:db8::"), false)
check("cidr4", validate.is_cidr4("10.0.0.0/24"), true)
check("cidr4 len", validate.is_cidr4("10.0.0.0/33"), false)
check("cidr4 junk", validate.is_cidr4("10.0.0.0/24;x"), false)
check("pubkey", validate.is_pubkey(KEY), true)
check("pubkey short", validate.is_pubkey("abc="), false)
check("pubkey junk", validate.is_pubkey("mNi1Ci3wA2ZkYtQ4pC0b4mU9aZ1x5fQ0uJ3e8l7V;2s="), false)
check("pubkey nl", validate.is_pubkey(KEY:sub(1, 43) .. "=\n"), false)
check("ep v4", validate.is_endpoint("192.0.2.1:51820"), true)
check("ep v6", validate.is_endpoint("[2001:db8::1]:51820"), true)
check("ep name", validate.is_endpoint("gw01.example.org:51820"), true)
check("ep ;", validate.is_endpoint("[::1;cmd]:51820"), false)
check("ep ; name", validate.is_endpoint("gw.example.org;reboot:51820"), false)
check("ep $()", validate.is_endpoint("$(reboot).example.org:51820"), false)
check("ep port", validate.is_endpoint("192.0.2.1:70000"), false)
check("ep no port", validate.is_endpoint("192.0.2.1"), false)
check("ep _ name", validate.is_endpoint("gw_1.example.org:51820"), true)
-- Whole answers.
local function peer(i)
	return { id = i, pubkey = OTHER, endpoint = "gw0" .. i .. ".example.org:51820", address4 = "10.0.0.1",
		address6 = "fe80::" .. i }
end
local function answer()
	return {
		nonce = "x", time = 1700000000, id = 7, mtu = 1375, wg_keepalive = 25, retry = 120,
		range4 = "10.0.0.0/24", address4 = "10.0.0.1", range6 = "2001:db8:1::/64", address6 = "2001:db8:1::1",
		xlat_range6 = "2001:db8:1:1::/64", concentrators = { peer(1), peer(2) },
	}
end
check("valid", validate.config(answer()), true)
check("no id", validate.config({ nonce = "x", retry = 300 }), true)

local c = answer()
c.id = KEY
check("pubkey as id", validate.config(c), true)
c = answer()
c.time = 1700000000.25
check("fractional time", validate.config(c), true)

c = answer()
c.concentrators[1].endpoint = "[::1;reboot]:51820"
local ok, why = validate.config(c)
check("bad endpoint", ok, false)
check("bad endpoint names the field", why, "invalid concentrators[1].endpoint")

c = answer()
c.time = "1;reboot"
check("bad time", validate.config(c), false)
c = answer()
c.mtu = 70000
check("bad mtu", validate.config(c), false)
c = answer()
c.address6 = "fe80::1;x"
check("bad address6", validate.config(c), false)
c = answer()
c.concentrators[2].pubkey = "x"
check("bad pubkey", validate.config(c), false)
c = answer()
c.concentrators = {}
check("no concentrators", validate.config(c), true)
c = answer()
c.address4 = "010.0.0.1"
check("leading zero", validate.config(c), false)
c = answer()
c.xlat_range6 = nil
check("no xlat", validate.config(c), true)

if failed > 0 then
	os.exit(1)
end
print("ok")
