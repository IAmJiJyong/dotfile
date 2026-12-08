local lgi = require("lgi")

local Gtk = lgi.require("Gtk", "4.0")
local Gio = lgi.Gio
local GLib = lgi.GLib
local Json = lgi.Json
local Pango = lgi.Pango
local PangoCairo = lgi.PangoCairo

-- ============================================================
-- Configuration
-- ============================================================

local SOCKET_PATH = "/tmp/mpv.sock"
local MODULE_NAME = "mpv-subtitle"

local SCROLL_SPEED = 60
local INITIAL_DELAY = 0.3

local RECONNECT_INTERVAL = 1.0
local CONNECT_TIMEOUT = 3

local STYLE_UPDATE_INTERVAL = 0.2

local FALLBACK_FONT = "Noto Sans CJK TC 10"

local DEBUG = true

local OBSERVE_COMMAND = [[{"command":["observe_property",1,"sub-text"],"request_id":1}]] .. "\n"

-- ============================================================
-- State
-- ============================================================

local state = {
	-- Connection
	client = nil,
	connection = nil,
	input = nil,
	output = nil,
	cancellable = nil,

	connected = false,
	connecting = false,

	last_connect = -math.huge,
	last_connection_error = nil,

	-- Subtitle
	subtitle = "",
	start_time = 0,

	-- Rendering
	layout = nil,
	text_width = 0,
	text_height = 0,
	dirty = true,

	-- Diagnostics
	first_draw = true,
	last_error = nil,
}

local style = {
	widget = nil,

	font = Pango.FontDescription.from_string(FALLBACK_FONT),

	font_key = nil,
	color_key = nil,

	red = 0.9,
	green = 0.9,
	blue = 0.9,
	alpha = 1.0,

	last_update = -math.huge,
	last_error = nil,
}

local parser = Json.Parser.new()

-- ============================================================
-- Utilities
-- ============================================================

local function monotonic()
	return GLib.get_monotonic_time() / 1000000
end

local function log(level, message)
	if level == "DEBUG" and not DEBUG then
		return
	end

	print(string.format("[MPV-SUBTITLE][%s] %s", level, tostring(message)))
end

local function normalize(text)
	if type(text) ~= "string" then
		return ""
	end

	return text:gsub("[\r\n]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

-- ============================================================
-- Subtitle State
-- ============================================================

local function set_subtitle(text)
	text = normalize(text)

	if text == state.subtitle then
		return
	end

	state.subtitle = text
	state.start_time = monotonic()
	state.dirty = true

	log("DEBUG", "Subtitle: " .. text)
end

-- ============================================================
-- GTK Widget Tree
-- ============================================================

local function find_widget(widget, predicate)
	if not widget then
		return nil
	end

	if predicate(widget) then
		return widget
	end

	local child = widget:get_first_child()

	while child do
		local found = find_widget(child, predicate)

		if found then
			return found
		end

		child = child:get_next_sibling()
	end

	return nil
end

local function find_module()
	local windows = Gtk.Window.get_toplevels()

	for index = 0, windows:get_n_items() - 1 do
		local window = windows:get_item(index)

		local widget = find_widget(window, function(candidate)
			return candidate:get_name() == MODULE_NAME
		end)

		if widget then
			return widget
		end
	end

	return nil
end

local function find_drawing_area(widget)
	return find_widget(widget, function(candidate)
		return candidate:get_css_name() == "drawingarea"
	end)
end

local function get_widget()
	if style.widget then
		if style.widget:get_root() then
			return style.widget
		end

		style.widget = nil
		style.font_key = nil
		style.color_key = nil

		state.layout = nil
		state.dirty = true
	end

	local module = find_module()

	if not module then
		return nil
	end

	-- Prefer the actual DrawingArea rather than
	-- the outer module container.
	local widget = find_drawing_area(module) or module

	style.widget = widget

	state.layout = nil
	state.dirty = true

	log("INFO", "Module found: " .. module:get_name())

	log("INFO", "Widget name: " .. widget:get_name())

	log("INFO", "CSS node: " .. widget:get_css_name())

	log("DEBUG", "CSS classes: " .. table.concat(widget:get_css_classes(), ", "))

	return widget
end

-- ============================================================
-- GTK CSS Color
-- ============================================================

local function read_color(widget)
	-- Prefer modern GTK4 API.
	local ok, color = pcall(function()
		return widget:get_color()
	end)

	if ok and color then
		return color
	end

	-- Compatibility fallback.
	return widget:get_style_context():get_color()
end

local function update_color(widget)
	local color = read_color(widget)

	if not color then
		return
	end

	local color_key = string.format("%.4f, %.4f, %.4f, %.4f", color.red, color.green, color.blue, color.alpha)

	if color_key == style.color_key then
		return
	end

	style.red = color.red
	style.green = color.green
	style.blue = color.blue
	style.alpha = color.alpha

	style.color_key = color_key

	log("DEBUG", "CSS color: rgba(" .. color_key .. ")")
end

-- ============================================================
-- GTK CSS Font
-- ============================================================

local function update_font(widget)
	local context = widget:get_pango_context()

	if not context then
		return
	end

	local font = context:get_font_description()

	if not font then
		return
	end

	local font_key = font:to_string()

	if font_key == style.font_key then
		return
	end

	style.font = font:copy()
	style.font_key = font_key

	-- Recreate the layout when the CSS font changes.
	state.layout = nil
	state.dirty = true

	log("DEBUG", "CSS font: " .. font_key)
end

-- ============================================================
-- CSS Style Synchronization
-- ============================================================

local function read_style()
	local widget = get_widget()

	if not widget then
		return false
	end

	update_color(widget)
	update_font(widget)

	return true
end

local function update_style()
	local now = monotonic()

	if now - style.last_update < STYLE_UPDATE_INTERVAL then
		return
	end

	style.last_update = now

	local ok, result = pcall(read_style)

	if not ok then
		local message = tostring(result)

		if message ~= style.last_error then
			style.last_error = message

			log("WARN", "CSS error: " .. message)
		end

		return
	end

	if not result then
		local message = "Widget not found: " .. MODULE_NAME

		if message ~= style.last_error then
			style.last_error = message

			log("WARN", message)
		end

		return
	end

	style.last_error = nil
end

local function apply_text_color(cr)
	cr:set_source_rgba(style.red, style.green, style.blue, style.alpha)
end

-- ============================================================
-- JSON Parsing
-- ============================================================

local function get_string(object, key)
	if not object:has_member(key) then
		return nil
	end

	local node = object:get_member(key)

	if not node or node:is_null() then
		return nil
	end

	if node:get_node_type() ~= "VALUE" then
		return nil
	end

	return node:get_string()
end

local function handle_message(line)
	if not line or line == "" then
		return
	end

	local loaded, err = parser:load_from_data(line, -1)

	if not loaded then
		log("WARN", "JSON parsing failed: " .. tostring(err))

		return
	end

	local root = parser:get_root()

	if not root or root:get_node_type() ~= "OBJECT" then
		return
	end

	local object = root:get_object()

	if not object then
		return
	end

	local event = get_string(object, "event")
	local name = get_string(object, "name")

	if event == "property-change" and name == "sub-text" then
		set_subtitle(get_string(object, "data") or "")
	elseif event == "shutdown" or event == "end-file" or event == "start-file" then
		set_subtitle("")
	elseif object:has_member("request_id") then
		local error_message = get_string(object, "error")

		if error_message == "success" then
			log("INFO", "MPV subscription accepted")
		else
			log("WARN", "MPV response: " .. tostring(error_message))
		end
	end
end

-- ============================================================
-- Connection Management
-- ============================================================

local function disconnect(reason)
	local connection = state.connection
	local cancellable = state.cancellable

	-- Invalidate previous callbacks.
	state.client = nil
	state.connection = nil
	state.input = nil
	state.output = nil
	state.cancellable = nil

	state.connected = false
	state.connecting = false

	state.last_connect = monotonic()

	if cancellable then
		cancellable:cancel()
	end

	if connection then
		pcall(function()
			connection:close_async(GLib.PRIORITY_DEFAULT, nil, function(source, result)
				pcall(function()
					source:close_finish(result)
				end)
			end)
		end)
	end

	set_subtitle("")

	if reason and reason ~= state.last_connection_error then
		state.last_connection_error = reason

		log("DEBUG", reason)
	end
end

-- ============================================================
-- Protected Async Callback
-- ============================================================

local function guarded(cancellable, callback)
	return function(source, result)
		if cancellable ~= state.cancellable then
			return
		end

		local ok, err = xpcall(function()
			callback(source, result)
		end, debug.traceback)

		if not ok then
			log("ERROR", err)

			disconnect("Async callback failed")
		end
	end
end

-- ============================================================
-- Asynchronous Reading
-- ============================================================

local read_next

read_next = function()
	if not state.connected or not state.input then
		return
	end

	local cancellable = state.cancellable

	state.input:read_line_async(
		GLib.PRIORITY_DEFAULT,
		cancellable,

		guarded(cancellable, function(source, result)
			local line, length_or_error = source:read_line_finish_utf8(result)

			if line == nil then
				disconnect("MPV disconnected: " .. tostring(length_or_error))

				return
			end

			local ok, err = pcall(handle_message, line)

			if not ok then
				log("WARN", "JSON handling failed: " .. tostring(err))
			end

			read_next()
		end)
	)
end

-- ============================================================
-- Asynchronous Writing
-- ============================================================

local function write_command(command, offset)
	if not state.connected or not state.output then
		return
	end

	offset = offset or 1

	local remaining = command:sub(offset)

	if remaining == "" then
		log("INFO", "Subscribed to sub-text")

		read_next()

		return
	end

	local cancellable = state.cancellable
	local bytes = GLib.Bytes.new(remaining)

	state.output:write_bytes_async(
		bytes,
		GLib.PRIORITY_DEFAULT,
		cancellable,

		guarded(cancellable, function(source, result)
			local written, err = source:write_bytes_finish(result)

			if not written or written <= 0 then
				disconnect("Write failed: " .. tostring(err))

				return
			end

			-- Handle partial writes.
			write_command(command, offset + written)
		end)
	)
end

-- ============================================================
-- Asynchronous Connection
-- ============================================================

local function connect()
	if state.connected or state.connecting then
		return
	end

	local now = monotonic()

	if now - state.last_connect < RECONNECT_INTERVAL then
		return
	end

	state.last_connect = now
	state.connecting = true

	local client = Gio.SocketClient.new()

	local address = Gio.UnixSocketAddress.new(SOCKET_PATH)

	local cancellable = Gio.Cancellable.new()

	client:set_timeout(CONNECT_TIMEOUT)

	state.client = client
	state.cancellable = cancellable

	client:connect_async(
		address,
		cancellable,

		guarded(cancellable, function(source, result)
			state.connecting = false

			local connection, err = source:connect_finish(result)

			if not connection then
				disconnect("Connection failed: " .. tostring(err))

				return
			end

			state.connection = connection

			-- Do not disconnect while subtitles are idle.
			connection:get_socket():set_timeout(0)

			state.input = Gio.DataInputStream.new(connection:get_input_stream())

			state.output = connection:get_output_stream()

			state.connected = true
			state.last_connection_error = nil

			log("INFO", "Connected: " .. SOCKET_PATH)

			write_command(OBSERVE_COMMAND)
		end)
	)
end

-- ============================================================
-- Pango Layout
-- ============================================================

local function create_layout(cr)
	local layout

	if style.widget then
		-- Inherit the GTK Widget's Pango context.
		layout = style.widget:create_pango_layout("")
	else
		-- Fallback when the GTK Widget is unavailable.
		layout = PangoCairo.create_layout(cr)

		layout:set_font_description(style.font)
	end

	layout:set_single_paragraph_mode(true)
	layout:set_width(-1)

	layout:set_ellipsize(Pango.EllipsizeMode.NONE)

	return layout
end

local function update_layout(cr)
	if not state.layout then
		state.layout = create_layout(cr)
		state.dirty = true
	end

	PangoCairo.update_layout(cr, state.layout)

	if not state.dirty then
		return
	end

	state.layout:set_text(state.subtitle, -1)

	state.text_width, state.text_height = state.layout:get_pixel_size()

	state.dirty = false

	log("DEBUG", string.format("Text size: %dx%d", state.text_width, state.text_height))
end

-- ============================================================
-- Scrolling
-- ============================================================

local function calculate_offset(width)
	local overflow = math.max(0, state.text_width - width)

	if overflow == 0 then
		return 0
	end

	local elapsed = math.max(0, monotonic() - state.start_time - INITIAL_DELAY)

	return math.min(overflow, elapsed * SCROLL_SPEED)
end

-- ============================================================
-- Cairo Rendering
-- ============================================================

local function render(cr, width, height)
	if state.first_draw then
		state.first_draw = false

		log("INFO", string.format("First draw: %dx%d", width, height))
	end

	-- Maintain MPV IPC connection.
	connect()

	-- Synchronize GTK CSS settings.
	update_style()

	if width <= 0 or height <= 0 then
		return
	end

	if state.subtitle == "" then
		return
	end

	update_layout(cr)

	local offset = calculate_offset(width)

	local y = (height - state.text_height) / 2

	cr:save()

	local ok, err = pcall(function()
		-- Clip the subtitle to the drawing area.
		cr:rectangle(0, 0, width, height)

		cr:clip()

		-- Inherit the GTK CSS foreground color.
		apply_text_color(cr)

		cr:move_to(-offset, y)

		PangoCairo.show_layout(cr, state.layout)
	end)

	cr:restore()

	if not ok then
		error(err)
	end
end

-- ============================================================
-- Ironbar Entry Point
-- ============================================================

local function draw(cr, width, height)
	local ok, err = xpcall(function()
		render(cr, width, height)
	end, debug.traceback)

	if not ok then
		local message = tostring(err)

		if message ~= state.last_error then
			state.last_error = message

			log("ERROR", message)
		end

		if state.connecting then
			disconnect("Connection initialization failed")
		end
	else
		state.last_error = nil
	end
end

-- ============================================================
-- Initialization
-- ============================================================

log("INFO", "Module loaded")
log("INFO", "Module: " .. MODULE_NAME)
log("INFO", "Socket: " .. SOCKET_PATH)

return draw
