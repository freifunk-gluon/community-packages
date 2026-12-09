-- SPDX-License-Identifier: AGPL-3.0-only

if need_table({'erx_migrate'}, nil, false) then
	-- board name -> model name looked up in the manifest
	need_table({'erx_migrate', 'targets'}, function(target)
		local board = target[#target]
		need(target, function()
			return board == 'ubnt,edgerouter-x' or board == 'ubnt,edgerouter-x-sfp'
		end, nil, "keyed by 'ubnt,edgerouter-x' or 'ubnt,edgerouter-x-sfp'")
		need_string_match(target, '^[0-9a-zA-Z%-]+$')
	end)
	-- autoupdater branch -> directories with the signed manifest of the target
	-- release; requested directly, without the autoupdater redirect
	need_table({'erx_migrate', 'sources'}, function(branch)
		need_alphanumeric_key(branch)
		need_string_array_match(branch, '^https?://')
	end)
	-- shell glob for the allowed target version, e.g. 'v2025.1.*'
	need_string_match({'erx_migrate', 'version_pattern'}, '^.+$', false)
	need_number_range({'erx_migrate', 'min_uptime'}, 0, 604800, false)
	need_number_range({'erx_migrate', 'max_attempts'}, 1, 20, false)
	-- strict: sysfs counter and nanddump; nanddump; sysfs (see README)
	need_one_of({'erx_migrate', 'bad_block_policy'}, {'strict', 'nanddump', 'sysfs'}, false)
end
