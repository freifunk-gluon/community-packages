-- Checks of the answer of the config service before the node acts on it.

local validate = {}

-- Seconds between two requests to the config service, if the answer
-- carries no usable "retry". The bounds keep a broken value from becoming
-- a tight loop or a node that never asks again.
local RETRY_DEFAULT = 120
local RETRY_MIN = 10
local RETRY_MAX = 3600

-- The seconds to wait until the next request.
function validate.retry(value)
	if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return RETRY_DEFAULT
	end
	value = math.floor(value)
	if value < RETRY_MIN then
		return RETRY_MIN
	end
	if value > RETRY_MAX then
		return RETRY_MAX
	end
	return value
end

return validate
