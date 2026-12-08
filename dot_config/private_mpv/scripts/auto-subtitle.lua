local mp = require("mp")
local msg = require("mp.msg")
local options = require("mp.options")

-- ============================================================
-- Configuration
-- ============================================================

local config = {
	enabled = true,
	fallback_lang = "zh, en",
	disable_if_unmatched = false,
	prefer_non_forced = true,
	prefer_non_sdh = true,
	show_osd = true,
}

options.read_options(config, "auto-subtitle")

-- ============================================================
-- Language Mapping
-- ============================================================

local language_map = {
	eng = "en",

	jpn = "ja",
	jp = "ja",

	zho = "zh",
	chi = "zh",
	cmn = "zh",
	cht = "zh",
	chs = "zh",

	kor = "ko",

	fre = "fr",
	fra = "fr",

	ger = "de",
	deu = "de",

	spa = "es",
	rus = "ru",
	ita = "it",
	por = "pt",
	tha = "th",
	vie = "vi",
	ind = "id",

	dut = "nl",
	nld = "nl",
}

local function normalize_lang(lang)
	if not lang then
		return nil
	end

	lang = lang:lower()
	lang = lang:gsub("_", "-")
	lang = lang:match("^[^-]+")

	if lang == "" or lang == "und" then
		return nil
	end

	return language_map[lang] or lang
end

-- ============================================================
-- Subtitle Ranking
-- ============================================================

local function is_sdh(track)
	local title = (track.title or ""):lower()

	return track["hearing-impaired"] == true
		or title:find("%f[%a]sdh%f[%A]") ~= nil
		or title:find("%f[%a]cc%f[%A]") ~= nil
		or title:find("hearing impaired", 1, true) ~= nil
end

local function subtitle_score(track)
	local score = 0

	if config.prefer_non_forced and not track.forced then
		score = score + 100
	end

	if config.prefer_non_sdh and not is_sdh(track) then
		score = score + 20
	end

	if track.default then
		score = score + 5
	end

	return score
end

local function find_subtitle(tracks, lang)
	if not lang then
		return nil
	end

	local best_track = nil
	local best_score = -math.huge

	for _, track in ipairs(tracks) do
		if track.type == "sub" and normalize_lang(track.lang) == lang then
			local score = subtitle_score(track)

			if score > best_score then
				best_track = track
				best_score = score
			end
		end
	end

	return best_track
end

-- ============================================================
-- Subtitle Selection
-- ============================================================

local file_loaded = false

local function select_subtitle()
	if not config.enabled or not file_loaded then
		return
	end

	local tracks = mp.get_property_native("track-list") or {}
	local aid = tonumber(mp.get_property("aid"))
	local audio_track = nil

	-- Find current audio track

	for _, track in ipairs(tracks) do
		if track.type == "audio" and track.id == aid then
			audio_track = track
			break
		end
	end

	if not audio_track then
		return
	end

	local audio_lang = normalize_lang(audio_track.lang)

	msg.info("Audio language: " .. (audio_lang or "unknown"))

	-- Match audio language

	local subtitle = find_subtitle(tracks, audio_lang)

	-- Fallback languages

	if not subtitle then
		for lang in config.fallback_lang:gmatch("[^,%s]+") do
			subtitle = find_subtitle(tracks, normalize_lang(lang))

			if subtitle then
				break
			end
		end
	end

	-- Apply subtitle

	if subtitle then
		local current_sid = tonumber(mp.get_property("sid"))

		if current_sid == subtitle.id then
			return
		end

		mp.set_property_number("sid", subtitle.id)

		local name = subtitle.title or subtitle.lang or tostring(subtitle.id)

		msg.info("Selected subtitle: " .. name)

		if config.show_osd then
			mp.osd_message("Subtitle: " .. name, 2)
		end
	elseif config.disable_if_unmatched then
		mp.set_property("sid", "no")

		msg.info("No matching subtitle")

		if config.show_osd then
			mp.osd_message("No matching subtitle", 2)
		end
	end
end

-- ============================================================
-- Events
-- ============================================================

mp.register_event("start-file", function()
	file_loaded = false
end)

mp.register_event("file-loaded", function()
	file_loaded = true
	select_subtitle()
end)

mp.register_event("end-file", function()
	file_loaded = false
end)

mp.observe_property("aid", "native", function()
	select_subtitle()
end)

-- ============================================================
-- Key Bindings
-- ============================================================

mp.add_key_binding(nil, "toggle", function()
	config.enabled = not config.enabled

	if config.enabled then
		select_subtitle()
	end

	mp.osd_message("Auto Subtitle: " .. (config.enabled and "ON" or "OFF"), 2)
end)

mp.add_key_binding(nil, "match", select_subtitle)
