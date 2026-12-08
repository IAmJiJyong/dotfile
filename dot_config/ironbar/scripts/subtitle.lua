-- local lgi = require("lgi")
-- local Pango = lgi.Pango
-- local PangoCairo = lgi.PangoCairo
-- local GLib = lgi.GLib
--
-- -- Configuration
-- local FONT = "Noto Sans CJK TC 10"
-- local SCROLL_SPEED = 80 -- pixels/sec
-- local INITIAL_DELAY = 0.6
-- local POLL_INTERVAL = 0.05
--
-- local path = os.getenv("XDG_RUNTIME_DIR") .. "/mpv-subtitle.txt"
--
-- local font = Pango.FontDescription.from_string(FONT)
--
-- -- State
-- local subtitle = ""
-- local start_time = 0
-- local last_poll = -math.huge
--
-- local function monotonic()
-- 	return GLib.get_monotonic_time() / 1000000
-- end
--
-- local function read_subtitle()
-- 	local file = io.open(path, "r")
--
-- 	if not file then
-- 		return ""
-- 	end
--
-- 	local text = file:read("*a") or ""
-- 	file:close()
--
-- 	return text
-- end
--
-- local function draw(cr, width, height)
-- 	local now = monotonic()
--
-- 	-- Read subtitle at 20 Hz.
-- 	if now - last_poll >= POLL_INTERVAL then
-- 		last_poll = now
--
-- 		local text = read_subtitle()
--
-- 		if text ~= subtitle then
-- 			subtitle = text
-- 			start_time = now
-- 		end
-- 	end
--
-- 	if subtitle == "" then
-- 		return
-- 	end
--
-- 	-- Create Pango layout.
-- 	local layout = PangoCairo.create_layout(cr)
--
-- 	layout:set_font_description(font)
-- 	layout:set_single_paragraph_mode(true)
-- 	layout:set_text(subtitle, -1)
--
-- 	local text_width, text_height = layout:get_pixel_size()
--
-- 	-- Calculate horizontal offset.
-- 	local overflow = math.max(0, text_width - width)
--
-- 	local elapsed = math.max(0, now - start_time - INITIAL_DELAY)
--
-- 	local offset = math.min(overflow, elapsed * SCROLL_SPEED)
--
-- 	-- Vertically center text.
-- 	local y = (height - text_height) / 2
--
-- 	cr:save()
--
-- 	-- Clip content to the widget bounds.
-- 	cr:rectangle(0, 0, width, height)
-- 	cr:clip()
--
-- 	-- Text color.
-- 	cr:set_source_rgba(0.9, 0.9, 0.9, 1.0)
--
-- 	-- Pixel-level horizontal scrolling.
-- 	cr:move_to(-offset, y)
--
-- 	PangoCairo.show_layout(cr, layout)
--
-- 	cr:restore()
-- end
--
-- return draw
print("[TEST] Lua script loaded")

local file = io.open("/tmp/ironbar-cairo-test.log", "a")

if file then
	file:write("Script loaded\n")
	file:close()
end

local function draw(cr, width, height)
	local file = io.open("/tmp/ironbar-cairo-test.log", "a")

	if file then
		file:write(string.format("draw: width=%s height=%s cr=%s\n", tostring(width), tostring(height), tostring(cr)))

		file:close()
	end

	cr:set_source_rgb(1, 0, 0)
	cr:paint()
end

return draw
