--!strict
-- Text holds pure string primitives shared by the server and the read-only
-- client. It is the one home for how the package trims user-entered text
-- (prompts, chat titles, the passphrase, the API key).

local Text = {}

-- Returns `value` with leading and trailing whitespace removed.
function Text.trim(value: string): string
	return (value:gsub("^%s*(.-)%s*$", "%1"))
end

return Text
