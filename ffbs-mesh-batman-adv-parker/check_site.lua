-- /lib/gluon/radvd/arguments announces prefix6 next to the range of the
-- node, and uradvd always marks a prefix for SLAAC. Only a unique local
-- prefix keeps clients from using that second address as source for
-- internet traffic, which no concentrator routes back. Host bits make
-- uradvd exit, so reject them here as well.
local function is_ula_prefix64(prefix)
	if type(prefix) ~= 'string' then
		return false
	end

	local addr = prefix:lower():match('^(.+)/64$')
	if not addr then
		return false
	end

	-- Reject the malformed delimiter forms that the generic Gluon check
	-- lets through; uradvd would refuse them later.
	if addr:find(':::', 1, true)
			or (addr:sub(1, 1) == ':' and addr:sub(1, 2) ~= '::')
			or (addr:sub(-1) == ':' and addr:sub(-2) ~= '::')
			or select(2, addr:gsub('::', '')) > 1 then
		return false
	end

	local function parse_groups(s)
		local groups = {}
		for part in s:gmatch('[^:]+') do
			if #part > 4 or not part:match('^%x+$') then
				return nil
			end
			groups[#groups + 1] = tonumber(part, 16)
		end
		return groups
	end

	local left, right = addr:match('^(.*)::(.*)$')
	local groups
	if left then
		local l, r = parse_groups(left), parse_groups(right)
		if not l or not r or #l + #r > 7 then
			return false
		end
		groups = {}
		for _, v in ipairs(l) do groups[#groups + 1] = v end
		for _ = 1, 8 - #l - #r do groups[#groups + 1] = 0 end
		for _, v in ipairs(r) do groups[#groups + 1] = v end
	else
		groups = parse_groups(addr)
		if not groups or #groups ~= 8 then
			return false
		end
	end

	-- fc00::/7, with the low 64 bits empty
	return groups[1] >= 0xfc00 and groups[1] <= 0xfdff
		and groups[5] == 0 and groups[6] == 0
		and groups[7] == 0 and groups[8] == 0
end

need(in_domain({ 'prefix6' }), is_ula_prefix64, false,
	'be a unique local prefix (fc00::/7) without host bits, because the '
	.. 'nodes announce it to their clients next to their routed range')

-- Router lifetime and RA interval of /lib/gluon/radvd/arguments. Check the
-- RFC 4861 section 6.2.1 limits here, together with the fallbacks the script
-- uses for unset keys. uradvd additionally refuses a preferred lifetime
-- above the valid lifetime.
local function is_int(v)
	return type(v) == 'number' and v == math.floor(v)
end

local default_lifetime = need_number_range({ 'radvd', 'default_lifetime' }, 0, 9000, false)
local min_interval = need_number_range({ 'radvd', 'min_interval' }, 3, 1350, false)
local max_interval = need_number_range({ 'radvd', 'max_interval' }, 4, 1800, false)
local preferred_lifetime = need_number_range({ 'radvd', 'preferred_lifetime' }, 0, 9000, false)
local valid_lifetime = need_number_range({ 'radvd', 'valid_lifetime' }, 0, 9000, false)

for _, key in ipairs({ 'default_lifetime', 'min_interval', 'max_interval',
		'preferred_lifetime', 'valid_lifetime' }) do
	need({ 'radvd', key }, is_int, false, 'be an integer')
end

local max = max_interval or 50
need({ 'radvd', min_interval and 'min_interval' or 'max_interval' }, function()
	return (min_interval or 20) <= 0.75 * max
end, false, 'leave radvd.min_interval at most 0.75 * radvd.max_interval (20 and 50 when unset)')

-- uradvd refuses to start on a preferred lifetime above the valid lifetime.
-- Check the option that is set, so the fallback of the other one counts.
local preferred = preferred_lifetime or 120
local valid = valid_lifetime or 180
if valid_lifetime then
	need({ 'radvd', 'valid_lifetime' }, function(v) return preferred <= v end, true,
		'be at least radvd.preferred_lifetime (120 when unset)')
elseif preferred_lifetime then
	need({ 'radvd', 'preferred_lifetime' }, function(v) return v <= valid end, true,
		'be at most radvd.valid_lifetime (180 when unset)')
end

if default_lifetime and default_lifetime ~= 0 then
	need({ 'radvd', 'default_lifetime' }, function(v) return v >= 3 * max end, true,
		'be 0 or at least three times radvd.max_interval (50 when unset)')
end
