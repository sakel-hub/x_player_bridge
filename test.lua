-- Unit Test Runner for x_player_bridge
-- Tests modular mod overrides and settings toggles

package.path = "../x_player_api/?.lua;../x_player_api/?/init.lua;./?.lua;" .. package.path

local framework = require("tests.framework")
local mock_env = require("tests.mock_env")

mock_env.init()
framework.expose_globals()

describe("x_player_bridge Modular Architecture", function()
	local orig_get_modname = core.get_current_modname
	local orig_get_modpath = core.get_modpath

	local function reset_bridge_env()
		core.get_current_modname = function() return "x_player_bridge" end
		core.get_modpath = function(mod)
			if mod == "x_player_bridge" then
				return "."
			elseif mod == "x_player_api" or mod == "player_api" then
				return "../x_player_api"
			end
			if core._enabled_mods[mod] then
				return "/mods/" .. mod
			end
			return nil
		end
		core.settings._values = {}
		core._on_mods_loaded = {}
		rawset(_G, "armor", {
			update_player_visuals = function() end,
			load_armor_inventory = function() end,
			set_player_armor = function() end,
			textures = {},
		})
		rawset(_G, "wieldview", {
			update_wielded_item = function() end,
			get_item_texture = function() return "item.png" end,
		})
		rawset(_G, "mcl_cozy", nil)
		rawset(_G, "mcl_player", nil)
		rawset(_G, "stamina", nil)
		rawset(_G, "sprint", nil)
		rawset(_G, "sprint_lite", nil)
		rawset(_G, "sum_jetpack", nil)
		rawset(_G, "SPRINT_METHOD", nil)
		rawset(_G, "x_player_bridge", nil)
		if x_player_api then
			x_player_api.enable_aux1_sprint = true
			x_player_api.enable_double_tap_sprint = true
			x_player_api.controls.locomotion_evaluators = {}
			x_player_api.controls.action_evaluators = {}
		end
	end

	it("loads 3d_armor integration when enabled and mod is present", function()
		reset_bridge_env()
		core._enabled_mods["3d_armor"] = true

		local player = mock_env.create_player("Sam")
		dofile("init.lua")

		assert.is_not_nil(x_player_bridge)
		assert.is_true(x_player_bridge.config.enable_3d_armor)

		-- Verify 3d_armor_character.b3d was registered with base_model inheritance
		local model = player_api.registered_models["3d_armor_character.b3d"]
		assert.is_not_nil(model)
		assert.equal("3d_armor_character.b3d", model.mesh)
		assert.equal("3d_armor_character.glb", model.mesh_glb)
		assert.equal("character.b3d", model.base_model)
		assert.is_not_nil(model.animations["walk"])
		assert.equal("3d_armor_character.b3d", player_api.resolve_model("3d_armor_character.glb"))

		-- Verify armor.update_player_visuals intercepts and sets model (colon syntax)
		for _, fn in ipairs(core._on_mods_loaded or {}) do fn() end
		armor.update_player_visuals(armor, player)
		local current_model = player_api.get_animation(player).model
		assert.equal("3d_armor_character.b3d", current_model)

		-- Verify dot-syntax calling convention armor.update_player_visuals(player)
		local received_self, received_player
		armor.update_player_visuals = function(s, p)
			received_self = s
			received_player = p
		end
		-- Re-wrap with 3d_armor module hook
		dofile("modules/equipment/3d_armor.lua")
		local mod_def = x_player_bridge.registered_modules["3d_armor"]
		if mod_def then
			mod_def:init()
			x_player_bridge.active_modules["3d_armor"] = mod_def
		end
		for _, fn in ipairs(core._on_mods_loaded or {}) do fn() end

		player_api.set_model(player, "character.b3d")
		armor.update_player_visuals(player)
		assert.equal("3d_armor_character.b3d", player_api.get_animation(player).model)
		assert.equal(armor, received_self)
		assert.equal(player, received_player)
	end)

	it("skips 3d_armor visual hooking when armor._is_x_player_armor is true", function()
		reset_bridge_env()
		core._enabled_mods["3d_armor"] = true
		armor._is_x_player_armor = true

		local original_update = function() end
		armor.update_player_visuals = original_update

		dofile("init.lua")

		assert.equal(original_update, armor.update_player_visuals)
		assert.is_nil(armor._x_player_bridge_wrapped)
	end)

	it("synchronizes armor inventory and visuals on player reconnect", function()
		reset_bridge_env()
		core._enabled_mods["3d_armor"] = true

		local loaded_player = nil
		local set_player = nil
		armor.load_armor_inventory = function(_self, p)
			loaded_player = p
		end
		armor.set_player_armor = function(_self, p)
			set_player = p
		end

		dofile("init.lua")

		local player = mock_env.join_player("Reconnector")
		assert.is_not_nil(player)
		assert.equal(player, loaded_player)
		assert.equal(player, set_player)
	end)

	it("retains GLB mesh and multitrack animations when 3d_armor registers before bridge", function()
		reset_bridge_env()
		core._enabled_mods["3d_armor"] = true

		-- Simulate 3d_armor loading first (as resolved by mod.conf dependency)
		player_api.register_model("3d_armor_character.b3d", {
			animation_speed = 30,
			textures = {"character.png", "blank.png", "blank.png"},
			animations = {
				stand = {x = 0, y = 79},
				walk = {x = 168, y = 187},
				wave = {x = 192, y = 196, override_local = true},
				point = {x = 196, y = 196, override_local = true},
			},
		})

		-- Bridge loads next
		dofile("init.lua")

		local model = player_api.registered_models["3d_armor_character.b3d"]
		assert.is_not_nil(model)
		assert.equal("3d_armor_character.b3d", model.mesh)
		assert.equal("3d_armor_character.glb", model.mesh_glb)
		assert.is_not_nil(model.animations_glb["walk"])
		assert.is_true(model.is_multitrack)

		-- Assert canonical emote frames from character.b3d overwrite 3d_armor's dummy mining downstroke ranges
		assert.equal(516, model.animations.wave.x)
		assert.equal(536, model.animations.wave.y)
		assert.equal(541, model.animations.point.x)
		assert.equal(556, model.animations.point.y)
		assert.equal(561, model.animations.cheer.x)
		assert.equal(581, model.animations.cheer.y)

		local player = mock_env.join_player("Alex")
		player_api.set_model(player, "3d_armor_character.b3d")
		player_api.set_animation(player, "walk")

		local proxies = player_api.get_visual_proxies(player)
		assert.is_not_nil(proxies)
		local played = proxies.glb._played_animations
		assert.is_true(#played > 0)
		assert.equal("walk", played[#played].track)
	end)

	it("skips 3d_armor integration when setting is disabled", function()
		reset_bridge_env()

		core._enabled_mods["3d_armor"] = true
		core.settings:set_bool("x_player_bridge.enable_3d_armor", false)

		-- Clear previous model if any
		player_api.registered_models["3d_armor_character.b3d"] = nil

		dofile("init.lua")

		assert.is_false(x_player_bridge.config.enable_3d_armor)
		assert.is_nil(player_api.registered_models["3d_armor_character.b3d"])
	end)

	it("loads wieldview integration and dynamically toggles 2D compositing based on enable_wield_item", function()
		reset_bridge_env()
		core._enabled_mods["wieldview"] = true
		player_api.enable_wield_item = true

		dofile("init.lua")
		for _, fn in ipairs(core._on_mods_loaded or {}) do fn() end

		assert.is_true(x_player_bridge.config.enable_wieldview)

		-- When 3D wield items are enabled, 2D wieldview compositing is suppressed to blank.png
		assert.equal("blank.png", wieldview.get_item_texture())

		-- When 3D wield items are disabled, 2D wieldview compositing is restored
		player_api.set_wield_item_enabled(false)
		assert.equal("item.png", wieldview.get_item_texture())

		-- When 3D wield items are re-enabled, 2D wieldview is suppressed again
		player_api.set_wield_item_enabled(true)
		assert.equal("blank.png", wieldview.get_item_texture())
	end)

	it("skips wieldview integration when setting is disabled", function()
		reset_bridge_env()
		core._enabled_mods["wieldview"] = true
		core.settings:set_bool("x_player_bridge.enable_wieldview", false)
		player_api.enable_wield_item = true

		dofile("init.lua")

		assert.is_false(x_player_bridge.config.enable_wieldview)
		assert.equal("item.png", wieldview.get_item_texture())
	end)

	it("loads skinsdb integration and registers redirect when enabled", function()
		reset_bridge_env()
		core._enabled_mods["skinsdb"] = true

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_skinsdb)
		local resolved = player_api.resolve_model("skinsdb_3d_armor_character_5.b3d")
		assert.equal("skinsdb_3d_armor_character_5.b3d", resolved)
		local legacy_resolved = player_api.resolve_model("skinsdb_3d_armor_character.b3d")
		assert.equal("skinsdb_3d_armor_character_5.b3d", legacy_resolved)
		assert.equal("skinsdb_3d_armor_character_5.b3d", player_api.resolve_model("skinsdb_3d_armor_character_5.glb"))
		assert.equal("skinsdb_3d_armor_character_5.b3d", player_api.resolve_model("skinsdb_3d_armor_character.glb"))

		-- Verify model registration schema and dual-model attributes
		local skins_model = player_api.registered_models["skinsdb_3d_armor_character_5.b3d"]
		assert.is_not_nil(skins_model)
		assert.equal("skinsdb_3d_armor_character_5.b3d", skins_model.mesh)
		assert.equal("skinsdb_3d_armor_character_5.glb", skins_model.mesh_glb)
		assert.equal("character.b3d", skins_model.base_model)
		assert.is_not_nil(skins_model.animations["walk"])
		assert.is_not_nil(skins_model.animations_glb["walk"])
		assert.equal(4, #skins_model.textures)

		-- Test 1.8 skin 4-slot preservation on skinsdb_3d_armor_character_5.b3d
		local player = mock_env.join_player("SkinsUser")
		x_player_api.set_model(player, "skinsdb_3d_armor_character_5.b3d")
		x_player_api.enable_wield_item = true

		player_api.set_textures(player, {
			"blank.png",
			"character_steve18.png",
			"3d_armor_chestplate.png",
			"wieldview_sword.png",
		})

		local textures = player_api.get_textures(player)
		assert.equal(4, #textures)
		assert.equal("blank.png", textures[1])
		assert.equal("character_steve18.png", textures[2])
		assert.equal("3d_armor_chestplate.png", textures[3])
		assert.equal("blank.png", textures[4]) -- Wield slot is blanked for 3D wield items

		-- Test 1.0 skin 4-slot preservation
		player_api.set_textures(player, {
			"character_alex10.png",
			"blank.png",
			"3d_armor_chestplate.png",
			"wieldview_sword.png",
		})
		local tex10_4slot = player_api.get_textures(player)
		assert.equal(4, #tex10_4slot)
		assert.equal("character_alex10.png", tex10_4slot[1])
		assert.equal("blank.png", tex10_4slot[2])
		assert.equal("3d_armor_chestplate.png", tex10_4slot[3])
		assert.equal("blank.png", tex10_4slot[4])

		-- Test composite 1.8 skin with cape on slot 1
		player_api.set_textures(player, {
			"clothing_cape.png",
			"character_steve18.png",
			"3d_armor_chestplate.png",
			"wieldview_sword.png",
		})
		local tex_cape_4slot = player_api.get_textures(player)
		assert.equal(4, #tex_cape_4slot)
		assert.equal("clothing_cape.png", tex_cape_4slot[1])
		assert.equal("character_steve18.png", tex_cape_4slot[2])
		assert.equal("3d_armor_chestplate.png", tex_cape_4slot[3])

		-- Test 3-slot fallback on 3d_armor_character.b3d
		-- (blank.png on slot 1, skin on slot 2, armor on slot 3, wield on slot 4)
		x_player_api.set_model(player, "3d_armor_character.b3d")
		player_api.set_textures(player, {
			"blank.png",
			"character_steve18.png",
			"3d_armor_chestplate.png",
			"wieldview_sword.png",
		})
		local textures3 = player_api.get_textures(player)
		assert.equal(3, #textures3)
		assert.equal("character_steve18.png", textures3[1])
		assert.equal("3d_armor_chestplate.png", textures3[2])
		assert.equal("blank.png", textures3[3])

		-- Test 1.0 skin normalization (skin on slot 1, blank.png on slot 2)
		player_api.set_textures(player, {
			"character_alex10.png",
			"blank.png",
			"3d_armor_chestplate.png",
			"wieldview_sword.png",
		})

		local tex10 = player_api.get_textures(player)
		assert.equal("character_alex10.png", tex10[1])
		assert.equal("3d_armor_chestplate.png", tex10[2])
		assert.equal("blank.png", tex10[3])

		-- Test composite 1.8 skin with cape on slot 1
		player_api.set_textures(player, {
			"clothing_cape.png",
			"character_steve18.png",
			"3d_armor_chestplate.png",
			"wieldview_sword.png",
		})
		local tex_cape = player_api.get_textures(player)
		assert.equal("character_steve18.png^clothing_cape.png", tex_cape[1])
		assert.equal("3d_armor_chestplate.png", tex_cape[2])
		assert.equal("blank.png", tex_cape[3])

		-- Test composite 1.0 skin with clothing overlay on slot 2
		player_api.set_textures(player, {
			"character_alex10.png",
			"clothing_shirt.png",
			"3d_armor_chestplate.png",
			"wieldview_sword.png",
		})
		local tex_shirt = player_api.get_textures(player)
		assert.equal("character_alex10.png^clothing_shirt.png", tex_shirt[1])
		assert.equal("3d_armor_chestplate.png", tex_shirt[2])
		assert.equal("blank.png", tex_shirt[3])

		-- Test 2D wield item preservation when enable_wield_item is false
		x_player_api.enable_wield_item = false
		player_api.set_textures(player, {
			"blank.png",
			"character_steve18.png",
			"3d_armor_chestplate.png",
			"wieldview_sword.png",
		})
		local tex_2d = player_api.get_textures(player)
		assert.equal("character_steve18.png", tex_2d[1])
		assert.equal("3d_armor_chestplate.png", tex_2d[2])
		assert.equal("wieldview_sword.png", tex_2d[3])
		x_player_api.enable_wield_item = true

		-- Test 1-slot model normalization (e.g. character.b3d)
		x_player_api.set_model(player, "character.b3d")
		player_api.set_textures(player, {
			"blank.png",
			"character_steve18.png",
			"3d_armor_chestplate.png",
			"wieldview_sword.png",
		})
		local tex_single = player_api.get_textures(player)
		assert.equal(1, #tex_single)
		assert.equal("character_steve18.png", tex_single[1])
	end)

	it("registers skinsdb 1.8 model and aliases when 3d_armor is not loaded", function()
		reset_bridge_env()
		core._enabled_mods["3d_armor"] = nil
		core._enabled_mods["skinsdb"] = true

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_skinsdb)
		assert.equal("skinsdb_3d_armor_character_5.b3d", player_api.resolve_model("skinsdb_3d_armor_character_5.b3d"))
		assert.equal("skinsdb_3d_armor_character_5.b3d", player_api.resolve_model("skinsdb_3d_armor_character.b3d"))
		assert.equal("skinsdb_3d_armor_character_5.b3d", player_api.resolve_model("skinsdb_3d_armor_character_5.glb"))
	end)

	it("skips skinsdb integration when setting is disabled", function()
		reset_bridge_env()
		core._enabled_mods["skinsdb"] = true
		core.settings:set_bool("x_player_bridge.enable_skinsdb", false)

		-- Clear redirect mapping
		player_api.model_redirects["skinsdb_3d_armor_character_5.b3d"] = nil

		dofile("init.lua")

		assert.is_false(x_player_bridge.config.enable_skinsdb)
		local resolved = player_api.resolve_model("skinsdb_3d_armor_character_5.b3d")
		assert.equal("skinsdb_3d_armor_character_5.b3d", resolved)
	end)

	it("preserves skinsdb 1.8 3D model and 4-slot textures when 3d_armor updates visuals", function()
		reset_bridge_env()
		core._enabled_mods["3d_armor"] = true
		core._enabled_mods["skinsdb"] = true

		-- Mock skinsdb skin object with 1.8 format and character_2199.png
		local mock_skin = {
			get_meta = function(_self, key)
				if key == "format" then return "1.8" end
				return nil
			end,
			get_texture = function(_self)
				return "character_2199.png"
			end,
			apply_skin_to_player = function(_self, p)
				player_api.set_model(p, "skinsdb_3d_armor_character_5.b3d")
				player_api.set_textures(p, {
					"blank.png",
					"character_2199.png",
					"3d_armor_chestplate.png",
					"wieldview_sword.png",
				})
			end,
		}

		_G.skins = {
			get_player_skin = function(_p)
				return mock_skin
			end,
			update_player_skin = function(p)
				mock_skin:apply_skin_to_player(p)
			end,
		}

		-- Mock 3d_armor update_player_visuals as skinsdb hooks it in skinsdb/init.lua:56
		armor.update_player_visuals = function(_self, p)
			if not p then return end
			local skin = skins.get_player_skin(p)
			skin:apply_skin_to_player(p)
		end

		dofile("init.lua")

		local player = mock_env.join_player("SkinTester")

		-- Execute armor:update_player_visuals (which goes through bridge_update_visuals hook)
		armor.update_player_visuals(armor, player)

		-- Verify model is NOT stomped to 3d_armor_character.b3d and remains skinsdb_3d_armor_character_5.b3d
		assert.equal("skinsdb_3d_armor_character_5.b3d", player_api.get_model_name(player))

		-- Verify 4-slot texture layout on player
		local textures = player_api.get_textures(player)
		assert.equal(4, #textures)
		assert.equal("blank.png", textures[1])
		assert.equal("character_2199.png", textures[2])
		assert.equal("3d_armor_chestplate.png", textures[3])
		assert.equal("blank.png", textures[4])

		-- Verify visual proxies received textures and use_texture_alpha
		local proxies = player_api.get_visual_proxies(player)
		assert.is_not_nil(proxies)
		local glb_props = proxies.glb:get_properties()
		assert.equal("skinsdb_3d_armor_character_5.glb", glb_props.mesh)
		assert.equal(4, #glb_props.textures)
		assert.equal("blank.png", glb_props.textures[1])
		assert.equal("character_2199.png", glb_props.textures[2])
		assert.equal("3d_armor_chestplate.png", glb_props.textures[3])
		assert.equal("blank.png", glb_props.textures[4])
		assert.is_false(glb_props.use_texture_alpha)

		-- Verify 3-slot caller array ({skin, armor, wield}) maps correctly to 4-slot model
		player_api.set_textures(player, {
			"character_2199.png",
			"3d_armor_diamond_chestplate.png",
			"blank.png",
		})
		local tex3to4 = player_api.get_textures(player)
		assert.equal(4, #tex3to4)
		assert.equal("blank.png", tex3to4[1])
		assert.equal("character_2199.png", tex3to4[2])
		assert.equal("3d_armor_diamond_chestplate.png", tex3to4[3])
		assert.equal("blank.png", tex3to4[4])

		local glb_props_after = proxies.glb:get_properties()
		assert.equal("3d_armor_diamond_chestplate.png", glb_props_after.textures[3])
		assert.equal("blank.png", glb_props_after.textures[4])

		_G.skins = nil
	end)

	it("loads shields integration and registers blocking predicate when enabled", function()
		reset_bridge_env()
		core._enabled_mods["shields"] = true
		core._enabled_mods["3d_armor"] = true

		local player = mock_env.create_player("ShieldKnight")
		armor.get_weared_armor_elements = function(_self, p)
			if p == player then
				return {shield = "shields:shield_wood"}
			end
			return {}
		end

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_shields)
		assert.is_not_nil(x_player_bridge.is_shield_equipped)
		assert.is_true(x_player_bridge.is_shield_equipped(player))

		-- Player holding a pickaxe (not a shield item) still blocks when RMB is pressed with equipped shield
		player.get_wielded_item = function()
			return {get_name = function() return "default:pick_steel" end}
		end
		player.get_player_control = function()
			return {RMB = true}
		end

		local state = player_api.get_player_state(player)
		assert.is_true(state.blocking)
		assert.equal("block", state.action)
	end)

	it("skips shields blocking predicate registration when x_player_armor is present", function()
		reset_bridge_env()
		core._enabled_mods["shields"] = true
		core._enabled_mods["3d_armor"] = true

		local registered_predicate = false
		local orig_register = x_player_api.register_blocking_predicate
		x_player_api.register_blocking_predicate = function(fn)
			registered_predicate = true
			return orig_register(fn)
		end

		rawset(_G, "x_player_armor", {})
		dofile("init.lua")
		rawset(_G, "x_player_armor", nil)

		assert.is_false(registered_predicate)
	end)

	it("skips shields integration when setting is disabled", function()
		reset_bridge_env()
		core._enabled_mods["shields"] = true
		core.settings:set_bool("x_player_bridge.enable_shields", false)

		dofile("init.lua")

		assert.is_false(x_player_bridge.config.enable_shields)
	end)

	it("registers, orders, and queries modules in x_player_bridge registry", function()
		reset_bridge_env()
		dofile("init.lua")

		assert.is_not_nil(x_player_bridge.modules)
		assert.is_not_nil(x_player_bridge.register_module)
		assert.is_not_nil(x_player_bridge.get_module)

		-- Verify default modules are registered
		assert.is_not_nil(x_player_bridge.get_module("3d_armor"))
		assert.is_not_nil(x_player_bridge.get_module("wieldview"))
		assert.is_not_nil(x_player_bridge.get_module("skinsdb"))
		assert.is_not_nil(x_player_bridge.get_module("shields"))
		assert.is_not_nil(x_player_bridge.get_module("simple_skins"))
		assert.is_not_nil(x_player_bridge.get_module("clothing"))
		assert.is_not_nil(x_player_bridge.get_module("wield3d"))
		assert.is_not_nil(x_player_bridge.get_module("bows"))
		assert.is_not_nil(x_player_bridge.get_module("stamina"))
		assert.is_not_nil(x_player_bridge.get_module("sprinting"))
		assert.is_not_nil(x_player_bridge.get_module("hangglider"))
		assert.is_not_nil(x_player_bridge.get_module("flyswim_compat"))
		assert.is_not_nil(x_player_bridge.get_module("emote"))

		-- Test registering a custom module
		local custom_inited = false
		local registered = x_player_bridge.register_module({
			id = "test_module",
			description = "Test Module",
			priority = 10,
			init = function()
				custom_inited = true
				return true
			end,
		})
		assert.is_true(registered)
		assert.is_not_nil(x_player_bridge.get_module("test_module"))
		x_player_bridge.init_modules()
		assert.is_true(custom_inited)

		-- Test duplicate registration prevention
		local dup = x_player_bridge.register_module({ id = "test_module" })
		assert.is_false(dup)
	end)

	it("integrates wield3d and suppresses external entity updates when native 3D wield items are enabled", function()
		reset_bridge_env()
		core._enabled_mods["wield3d"] = true

		local updated_entity = false
		rawset(_G, "wield3d", {
			update_entity = function(_player)
				updated_entity = true
			end,
		})

		player_api.enable_wield_item = true
		dofile("init.lua")
		for _, fn in ipairs(core._on_mods_loaded or {}) do fn() end

		assert.is_true(x_player_bridge.config.enable_wield3d)
		local player = mock_env.create_player("Wielder")

		-- Calling wield3d.update_entity while native 3D is active should be suppressed
		wield3d.update_entity(player)
		assert.is_false(updated_entity)

		-- Disabling native 3D should restore external update
		player_api.set_wield_item_enabled(false)
		wield3d.update_entity(player)
		assert.is_true(updated_entity)
	end)

	it("integrates simple_skins and synchronizes proxy textures on join", function()
		reset_bridge_env()
		core._enabled_mods["simple_skins"] = true

		rawset(_G, "skins", {
			skins = { ["SkinUser"] = "character_1" },
			get_skin_texture = function(_self, _name)
				return "character_1.png"
			end,
		})

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_simple_skins)
		local player = mock_env.join_player("SkinUser")
		assert.is_not_nil(player)
	end)

	it("integrates clothing mod and synchronizes composite wardrobe textures", function()
		reset_bridge_env()
		core._enabled_mods["clothing"] = true

		rawset(_G, "clothing", {
			player_textures = { ["Tailor"] = "clothing_shirt.png" },
		})

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_clothing)
		local player = mock_env.join_player("Tailor")
		assert.is_not_nil(player)
	end)

	it("integrates external bows mod and registers aiming and shoot actions", function()
		reset_bridge_env()
		core._enabled_mods["bows"] = true

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_bows)
		local player = mock_env.join_player("Archer")
		player.get_wielded_item = function()
			return { get_name = function() return "bows:bow_wood" end }
		end
		player.get_player_control = function()
			return { RMB = true }
		end

		local state = player_api.get_player_state(player)
		assert.is_true(state.aiming_bow)
		assert.equal("bow_aim", state.action)
	end)

	it("integrates stamina mod and maps sprint animation state", function()
		reset_bridge_env()
		core._enabled_mods["stamina"] = true

		rawset(_G, "stamina", {
			is_sprinting = function(player)
				return player:get_player_name() == "Sprinter"
			end,
		})

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_stamina)
		local player = mock_env.join_player("Sprinter")
		player.get_player_control = function()
			return { up = true }
		end

		local state = player_api.get_player_state(player)
		assert.equal("sprint", state.locomotion)
	end)

	it("disables aux1 sprint when stamina.sprint_aux is false", function()
		reset_bridge_env()
		core._enabled_mods["stamina"] = true
		rawset(_G, "stamina", {
			sprint_aux = false,
			is_sprinting = function() return false end,
		})

		dofile("init.lua")

		assert.is_false(x_player_api.enable_aux1_sprint)
		assert.is_true(x_player_api.enable_double_tap_sprint)
	end)

	it("disables both aux1 and double-tap sprint when stamina.sprint is false", function()
		reset_bridge_env()
		core._enabled_mods["stamina"] = true
		rawset(_G, "stamina", {
			settings = { sprint = false },
			is_sprinting = function() return false end,
		})

		dofile("init.lua")

		assert.is_false(x_player_api.enable_aux1_sprint)
		assert.is_false(x_player_api.enable_double_tap_sprint)
	end)

	it("suppresses sprint locomotion and drops to walk when stamina is exhausted", function()
		reset_bridge_env()
		core._enabled_mods["stamina"] = true
		local is_sprinting_val = true
		rawset(_G, "stamina", {
			is_sprinting = function() return is_sprinting_val end,
		})

		dofile("init.lua")

		local player = mock_env.join_player("ExhaustedRunner")
		player.get_player_control = function()
			return { up = true, aux1 = true }
		end
		player_api.controls.update_player_controls(player, 0.1)

		-- Initially sprinting
		local state = player_api.get_player_state(player)
		assert.equal("sprint", state.locomotion)

		-- Stamina runs out: is_sprinting returns false
		is_sprinting_val = false
		player._controls = { up = true, aux1 = true }
		local pstate = x_player_api.controls.player_states["ExhaustedRunner"]
		if pstate then pstate.controls = nil end
		player_api.controls.update_player_controls(player, 0.1)

		local state_exhausted = player_api.get_player_state(player)
		assert.equal("walk", state_exhausted.locomotion)
		assert.is_false(state_exhausted.sprinting)
	end)

	it("disables aux1 sprint when sprinting mod sets sprinting_use_aux1 to false", function()
		reset_bridge_env()
		core._enabled_mods["sprinting"] = true
		core.settings:set_bool("sprinting_use_aux1", false)

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_sprinting)
		assert.is_false(x_player_api.enable_aux1_sprint)
	end)

	it("maps sprint locomotion when external sprinting mod applies speed override", function()
		reset_bridge_env()
		core._enabled_mods["sprinting"] = true

		dofile("init.lua")

		local player = mock_env.join_player("FastMover")
		player._pos = { x = 0, y = 0.5, z = 0 }
		core.registered_nodes["default:dirt"] = { walkable = true }
		core.get_node_or_nil = function(pos)
			if pos.y < 0 then return { name = "default:dirt" } end
			return { name = "air" }
		end
		player.get_physics_override = function()
			return { speed = 1.5 }
		end
		player.get_player_control = function()
			return { up = true }
		end

		local state = player_api.get_player_state(player)
		assert.equal("sprint", state.locomotion)
		assert.is_true(state.sprinting)
	end)

	it("disables aux1 sprint when GunshipPenguin sprint mod SPRINT_METHOD is 0", function()
		reset_bridge_env()
		core._enabled_mods["sprint"] = true
		rawset(_G, "SPRINT_METHOD", 0)

		dofile("init.lua")

		assert.is_false(x_player_api.enable_aux1_sprint)
	end)

	it("synchronizes GunshipPenguin sprint.players state and suppresses sprint when moving is false", function()
		reset_bridge_env()
		core._enabled_mods["sprint"] = true
		rawset(_G, "sprint", {
			players = {
				["Penguin"] = { state = 1, moving = true },
			},
		})

		dofile("init.lua")

		local player = mock_env.join_player("Penguin")
		player._pos = { x = 0, y = 0.5, z = 0 }
		core.registered_nodes["default:dirt"] = { walkable = true }
		core.get_node_or_nil = function(pos)
			if pos.y < 0 then return { name = "default:dirt" } end
			return { name = "air" }
		end
		player.get_player_control = function()
			return { up = true }
		end

		local state = player_api.get_player_state(player)
		assert.equal("sprint", state.locomotion)

		-- Now simulate sprint mod stopping movement
		local sprint_mod = rawget(_G, "sprint")
		sprint_mod.players["Penguin"].moving = false
		sprint_mod.players["Penguin"].state = 0
		player._controls = { up = true, aux1 = true }
		local pstate = x_player_api.controls.player_states["Penguin"]
		if pstate then pstate.controls = nil end
		player_api.controls.update_player_controls(player, 0.1)

		local state_stopped = player_api.get_player_state(player)
		assert.equal("walk", state_stopped.locomotion)
	end)

	it("suppresses sprint locomotion when sprint_lite reports 0 stamina", function()
		reset_bridge_env()
		core._enabled_mods["sprint_lite"] = true
		local cur_stam = 100
		rawset(_G, "sprint_lite", {
			get_stamina = function(_name) return cur_stam end,
		})

		dofile("init.lua")

		local player = mock_env.join_player("LiteRunner")
		player._pos = { x = 0, y = 0.5, z = 0 }
		core.registered_nodes["default:dirt"] = { walkable = true }
		core.get_node_or_nil = function(pos)
			if pos.y < 0 then return { name = "default:dirt" } end
			return { name = "air" }
		end
		player.get_player_control = function()
			return { up = true, aux1 = true }
		end
		player_api.controls.update_player_controls(player, 0.1)

		local state = player_api.get_player_state(player)
		assert.equal("sprint", state.locomotion)

		-- Stamina depleted
		cur_stam = 0
		player._controls = { up = true, aux1 = true }
		local pstate = x_player_api.controls.player_states["LiteRunner"]
		if pstate then pstate.controls = nil end
		player_api.controls.update_player_controls(player, 0.1)

		local state_tired = player_api.get_player_state(player)
		assert.equal("walk", state_tired.locomotion)
	end)

	it("prevents sprint locomotion and maintains hover when flying or descending with sum_jetpack in air", function()
		reset_bridge_env()
		core._enabled_mods["sum_jetpack"] = true
		rawset(_G, "sum_jetpack", {
			is_flying = function(p) return p:get_player_name() == "Jetpacker" end,
		})

		dofile("init.lua")

		local player = mock_env.join_player("Jetpacker")
		player:get_meta():set_int("sum_jetpack:flying", 1)
		player.get_player_control = function()
			return { up = true, aux1 = true }
		end
		-- In air moving horizontally while holding aux1 (descending)
		player._pos = { x = 0, y = 100, z = 0 }
		player:set_velocity({ x = 4, y = -2, z = 0 })
		core.registered_nodes["default:dirt"] = { walkable = true }
		core.get_node_or_nil = function(_pos) return { name = "air" } end

		local state = player_api.get_player_state(player)
		assert.equal("hover", state.locomotion)
		assert.is_false(state.sprinting)

		-- In air hovering/descending vertically without horizontal speed
		player:set_velocity({ x = 0, y = -3, z = 0 })
		local state_descend = player_api.get_player_state(player)
		assert.equal("hover", state_descend.locomotion)
		assert.is_false(state_descend.sprinting)

		-- In air moving forward fast with jetpack without aux1
		player.get_player_control = function()
			return { up = true, aux1 = false }
		end
		player:set_velocity({ x = 8, y = 0, z = 0 })
		local state_fast = player_api.get_player_state(player)
		assert.equal("hover", state_fast.locomotion)
		assert.is_false(state_fast.sprinting)
	end)

	it("skips sprinting integration when setting is disabled", function()
		reset_bridge_env()
		core._enabled_mods["sprinting"] = true
		core.settings:set_bool("x_player_bridge.enable_sprinting", false)

		dofile("init.lua")

		assert.is_false(x_player_bridge.config.enable_sprinting)
		assert.is_false(x_player_bridge.is_module_active("sprinting"))
	end)

	it("integrates hangglider mod and triggers glide animation state", function()
		reset_bridge_env()
		core._enabled_mods["hangglider"] = true

		rawset(_G, "hangglider", {
			gliding = { ["Pilot"] = true },
		})

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_hangglider)
		local player = mock_env.join_player("Pilot")

		local state = player_api.get_player_state(player)
		assert.is_true(state.gliding)
	end)

	it("integrates emote mod and maps emote gestures to x_player_api actions", function()
		reset_bridge_env()
		core._enabled_mods["emote"] = true

		rawset(_G, "emote", {
			action = function(_player, _anim) end,
		})

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_emote)
		local player = mock_env.join_player("Socialite")

		emote.action(player, "wave")
		local state = player_api.get_player_state(player)
		assert.equal("wave", state.action)
	end)

	it("integrates carts mod and preserves standing locomotion when riding cart", function()
		reset_bridge_env()
		core._enabled_mods["carts"] = true

		core.registered_entities["carts:cart"] = {
			name = "carts:cart",
			railtype = 1,
		}

		dofile("init.lua")

		assert.is_true(x_player_bridge.config.enable_carts)
		assert.is_not_nil(x_player_bridge.is_player_in_cart)

		local player = mock_env.join_player("Miner")
		player_api.set_model(player, "character.glb")

		-- Without cart attachment: standing initially
		assert.is_false(x_player_bridge.is_player_in_cart(player))

		-- Attach player to cart
		local cart_obj = core.add_entity({x = 0, y = 0, z = 0}, "carts:cart")
		player:set_attach(cart_obj, "", {x = 0, y = -4.5, z = 0}, {x = 0, y = 0, z = 0})
		player_api.player_attached["Miner"] = true

		assert.is_true(x_player_bridge.is_player_in_cart(player))

		-- Locomotion state and animation must remain standing inside the cart
		local state = player_api.get_player_state(player)
		assert.equal("stand", state.locomotion)

		player_api.globalstep(0.1)
		assert.equal("stand", player_api.get_animation(player).animation)

		-- Mining / swinging while standing in cart
		player._controls = {dig = true, LMB = true, place = false, RMB = false}
		player_api.controls.update_player_controls(player, 0.1)
		local state_mining = player_api.get_player_state(player)
		assert.equal("stand", state_mining.locomotion)
		assert.equal("mine", state_mining.action)

		-- Cleanup
		player:set_detach()
		player_api.player_attached["Miner"] = false
		assert.is_false(x_player_bridge.is_player_in_cart(player))
	end)

	it("skips carts integration when setting is disabled", function()
		reset_bridge_env()
		core._enabled_mods["carts"] = true
		core.settings:set_bool("x_player_bridge.enable_carts", false)

		dofile("init.lua")

		assert.is_false(x_player_bridge.config.enable_carts)
	end)

	it("verifies 3d_armor_character.glb bow animation keeps Body translation locked and counter-rotates legs", function()
		local f = io.open("models/3d_armor_character.glb", "rb")
		assert.is_not_nil(f, "models/3d_armor_character.glb must be readable")
		local data = f:read("*all")
		f:close()

		local json_len = mock_env.read_u32_le(data, 13)
		assert.is_true(json_len > 0, "JSON length must be positive")
		local json_str = data:sub(21, 20 + json_len)
		local parsed = core.parse_json(json_str)
		assert.is_not_nil(parsed, "Failed to parse 3d_armor_character.glb JSON chunk")

		local bin_data_start = 21 + json_len + 8

		local bow_anim
		for _, a in ipairs(parsed.animations or {}) do
			if a.name == "bow" then
				bow_anim = a
				break
			end
		end
		assert.is_not_nil(bow_anim, "bow animation not found in 3d_armor_character.glb")

		local body_trans_ch, leg_r_rot_ch, leg_l_rot_ch
		for _, ch in ipairs(bow_anim.channels) do
			local node_name = parsed.nodes[ch.target.node + 1].name
			local path = ch.target.path
			if node_name == "Body" and path == "translation" then
				body_trans_ch = ch
			elseif node_name == "Leg_Right" and path == "rotation" then
				leg_r_rot_ch = ch
			elseif node_name == "Leg_Left" and path == "rotation" then
				leg_l_rot_ch = ch
			end
		end

		assert.is_not_nil(body_trans_ch, "Body translation channel missing in bow")
		assert.is_not_nil(leg_r_rot_ch, "Leg_Right rotation channel missing in bow")
		assert.is_not_nil(leg_l_rot_ch, "Leg_Left rotation channel missing in bow")

		-- Body translation locked to 6.75
		local bt_sampler = bow_anim.samplers[body_trans_ch.sampler + 1]
		local bt_acc = parsed.accessors[bt_sampler.output + 1]
		local bt_bv = parsed.bufferViews[bt_acc.bufferView + 1]
		local bt_offset = bin_data_start + (bt_bv.byteOffset or 0) + (bt_acc.byteOffset or 0)
		assert.equal(4, bt_acc.count, "Body translation should have 4 keyframes")

		for k = 0, bt_acc.count - 1 do
			local x = mock_env.read_f32_le(data, bt_offset + k * 12)
			local y = mock_env.read_f32_le(data, bt_offset + k * 12 + 4)
			local z = mock_env.read_f32_le(data, bt_offset + k * 12 + 8)
			assert.is_true(math.abs(x - 0.0) < 1e-4, "Body translation x must be 0.0")
			assert.is_true(math.abs(y - 6.75) < 1e-3, "Body translation y must be locked to 6.75")
			assert.is_true(math.abs(z - 0.0) < 1e-4, "Body translation z must be 0.0")
		end

		-- Legs counter-rotation
		local function verify_leg_rot(ch, leg_name)
			local sampler = bow_anim.samplers[ch.sampler + 1]
			local acc = parsed.accessors[sampler.output + 1]
			local bv = parsed.bufferViews[acc.bufferView + 1]
			local offset = bin_data_start + (bv.byteOffset or 0) + (acc.byteOffset or 0)
			assert.equal(4, acc.count, leg_name .. " should have 4 rotation keyframes")

			for _, k in ipairs({0, 3}) do
				local x = mock_env.read_f32_le(data, offset + k * 16)
				local y = mock_env.read_f32_le(data, offset + k * 16 + 4)
				local z = mock_env.read_f32_le(data, offset + k * 16 + 8)
				local w = mock_env.read_f32_le(data, offset + k * 16 + 12)
				assert.is_true(math.abs(math.abs(x) - 1.0) < 1e-4, leg_name .. " rest rot x must be 1.0 at key " .. k)
				assert.is_true(math.abs(y - 0.0) < 1e-4, leg_name .. " rest rot y must be 0.0 at key " .. k)
				assert.is_true(math.abs(z - 0.0) < 1e-4, leg_name .. " rest rot z must be 0.0 at key " .. k)
				assert.is_true(math.abs(w - 0.0) < 1e-4, leg_name .. " rest rot w must be 0.0 at key " .. k)
			end

			for _, k in ipairs({1, 2}) do
				local x = mock_env.read_f32_le(data, offset + k * 16)
				local y = mock_env.read_f32_le(data, offset + k * 16 + 4)
				local z = mock_env.read_f32_le(data, offset + k * 16 + 8)
				local w = mock_env.read_f32_le(data, offset + k * 16 + 12)
				assert.is_true(math.abs(math.abs(x) - 0.965926) < 1e-3, leg_name .. " counter rot x mismatch at key " .. k)
				assert.is_true(math.abs(y - 0.0) < 1e-4, leg_name .. " counter rot y mismatch at key " .. k)
				assert.is_true(math.abs(z - 0.0) < 1e-4, leg_name .. " counter rot z mismatch at key " .. k)
				assert.is_true(math.abs(math.abs(w) - 0.258819) < 1e-3, leg_name .. " counter rot w mismatch at key " .. k)
				assert.is_true(x * w < 0, leg_name .. " counter rot pitch sign must be opposite at key " .. k)
			end
		end

		verify_leg_rot(leg_r_rot_ch, "Leg_Right")
		verify_leg_rot(leg_l_rot_ch, "Leg_Left")
	end)

	it("dispatches on_dieplayer and on_respawnplayer to active modules", function()
		reset_bridge_env()
		dofile("init.lua")

		local died_called = false
		local respawn_called = false
		local test_player = mock_env.create_player("LifecycleHero")

		x_player_bridge.register_module("lifecycle_test", {
			description = "Test lifecycle hooks",
			setting = "x_player_bridge.enable_lifecycle_test",
			default_enabled = true,
			priority = 50,
			on_dieplayer = function(_self, p)
				assert.equal(test_player, p)
				died_called = true
			end,
			on_respawnplayer = function(_self, p)
				assert.equal(test_player, p)
				respawn_called = true
			end,
		})

		x_player_bridge.init_modules()

		for _, cb in ipairs(core._on_dieplayers) do
			cb(test_player)
		end
		assert.is_true(died_called)

		for _, cb in ipairs(core._on_respawnplayers) do
			cb(test_player)
		end
		assert.is_true(respawn_called)
	end)

	it("integrates mcl_cozy and preserves sit and lay animations on visual proxies", function()
		reset_bridge_env()
		core._enabled_mods["mcl_cozy"] = true

		local mock_cozy
		mock_cozy = {
			players = {},
			sit = function(_pos, _node, p)
				mock_cozy.players[p:get_player_name()] = {vector.new(0, 0, 0), "sit"}
			end,
			lay = function(_pos, _node, p)
				mock_cozy.players[p:get_player_name()] = {vector.new(0, 0, 0), "lay"}
			end,
			stand_up = function(p)
				mock_cozy.players[p:get_player_name()] = nil
			end,
		}
		rawset(_G, "mcl_cozy", mock_cozy)

		core.registered_nodes["default:dirt"] = {walkable = true}
		core.get_node_or_nil = function(pos)
			if pos.y < 0 then
				return {name = "default:dirt"}
			end
			return {name = "air"}
		end

		dofile("init.lua")

		local player = mock_env.join_player("CozySitter")
		player._pos = {x = 0, y = 0.5, z = 0}
		player_api.set_model(player, "character.glb")
		local name = player:get_player_name()

		assert.is_true(x_player_bridge.is_module_active("mcl_cozy"))

		-- Test sitting
		mock_cozy.sit(nil, nil, player)
		assert.equal("sit", x_player_api.player_attached[name])
		local pstate = x_player_api.get_player_state(player)
		assert.equal("sit", pstate.locomotion)

		-- Test laying
		mock_cozy.lay(nil, nil, player)
		assert.equal("lay", x_player_api.player_attached[name])
		pstate = x_player_api.get_player_state(player)
		assert.equal("lay", pstate.locomotion)

		-- Test stand up
		mock_cozy.stand_up(player)
		assert.is_nil(x_player_api.player_attached[name])
		pstate = x_player_api.get_player_state(player)
		assert.equal("stand", pstate.locomotion)
	end)

	it("skips mcl_cozy integration when setting is disabled", function()
		reset_bridge_env()
		core._enabled_mods["mcl_cozy"] = true
		core.settings:set_bool("x_player_bridge.enable_mcl_cozy", false)

		dofile("init.lua")

		assert.is_false(x_player_bridge.is_module_active("mcl_cozy"))
	end)

	it("does not hook mcl_player.player_set_animation or let it override x_player_api locomotion", function()
		reset_bridge_env()
		core._enabled_mods["mcl_cozy"] = true
		core._enabled_mods["mcl_player"] = true

		local orig_mcl_anim = function() end
		local mock_mcl_player = {
			player_set_animation = orig_mcl_anim,
		}
		rawset(_G, "mcl_player", mock_mcl_player)

		local mock_cozy
		mock_cozy = {
			players = {},
			sit = function(_pos, _node, p)
				mock_cozy.players[p:get_player_name()] = {vector.new(0, 0, 0), "sit"}
			end,
			lay = function(_pos, _node, p)
				mock_cozy.players[p:get_player_name()] = {vector.new(0, 0, 0), "lay"}
			end,
			stand_up = function(p)
				mock_cozy.players[p:get_player_name()] = nil
			end,
		}
		rawset(_G, "mcl_cozy", mock_cozy)

		dofile("init.lua")

		assert.is_true(x_player_bridge.is_module_active("mcl_cozy"))
		assert.equal(orig_mcl_anim, mock_mcl_player.player_set_animation)
		assert.is_nil(mock_mcl_player._x_player_bridge_hooked)

		local player = mock_env.join_player("MinecloniaFlyer")
		player_api.set_model(player, "character.glb")

		x_player_api.set_animation(player, "hover", 30, true, nil, false)
		assert.equal("hover", x_player_api.get_animation(player).animation)

		-- Simulate per-tick mcl_player globalstep animation calls on Mineclonia
		mock_mcl_player.player_set_animation(player, "stand", 30)
		assert.equal("hover", x_player_api.get_animation(player).animation)
		mock_mcl_player.player_set_animation(player, "sneak_stand", 15)
		assert.equal("hover", x_player_api.get_animation(player).animation)
	end)

	it("syncs and cleans up player_attached when mcl_cozy.sit is called via unwrapped reference", function()
		reset_bridge_env()
		core._enabled_mods["mcl_cozy"] = true

		local mock_cozy
		mock_cozy = {
			players = {},
			sit = function(_pos, _node, p)
				mock_cozy.players[p:get_player_name()] = {vector.new(0, 0, 0), "sit"}
			end,
			lay = function(_pos, _node, p)
				mock_cozy.players[p:get_player_name()] = {vector.new(0, 0, 0), "lay"}
			end,
			stand_up = function(p)
				mock_cozy.players[p:get_player_name()] = nil
			end,
		}
		-- Simulate a mod (e.g. mcl_decor) capturing on_rightclick = mcl_cozy.sit before x_player_bridge loads
		local captured_sit = mock_cozy.sit
		rawset(_G, "mcl_cozy", mock_cozy)

		core.registered_nodes["default:dirt"] = {walkable = true}
		core.get_node_or_nil = function(pos)
			if pos.y < 0 then
				return {name = "default:dirt"}
			end
			return {name = "air"}
		end

		dofile("init.lua")

		local player = mock_env.join_player("DecorChairPlayer")
		player._pos = {x = 0, y = 0.5, z = 0}
		player_api.set_model(player, "character.glb")
		local name = player:get_player_name()

		captured_sit(nil, nil, player)
		local pstate = x_player_api.get_player_state(player)
		assert.equal("sit", pstate.locomotion)
		assert.equal("sit", x_player_api.player_attached[name])

		-- Simulate standing up without calling wrapped stand_up
		mock_cozy.players[name] = nil
		pstate = x_player_api.get_player_state(player)
		assert.equal("stand", pstate.locomotion)
		assert.is_nil(x_player_api.player_attached[name])

		-- Ensure unrelated attachments (e.g. boat/cart) are not clobbered when cozy clears
		captured_sit(nil, nil, player)
		x_player_api.get_player_state(player)
		assert.equal("sit", x_player_api.player_attached[name])
		mock_cozy.players[name] = nil
		x_player_api.player_attached[name] = true
		pstate = x_player_api.get_player_state(player)
		assert.is_true(x_player_api.player_attached[name])
		assert.equal("sit", pstate.locomotion)
		x_player_api.player_attached[name] = nil
	end)

	it("cleans up mcl_cozy attachment on lifecycle events without clobbering others", function()
		reset_bridge_env()
		core._enabled_mods["mcl_cozy"] = true

		local mock_cozy
		mock_cozy = {
			players = {},
			sit = function(_pos, _node, p)
				mock_cozy.players[p:get_player_name()] = {vector.new(0, 0, 0), "sit"}
			end,
			lay = function(_pos, _node, p)
				mock_cozy.players[p:get_player_name()] = {vector.new(0, 0, 0), "lay"}
			end,
			stand_up = function(p)
				mock_cozy.players[p:get_player_name()] = nil
			end,
		}
		rawset(_G, "mcl_cozy", mock_cozy)

		dofile("init.lua")

		local player = mock_env.join_player("CozyLifecyclePlayer")
		player_api.set_model(player, "character.glb")
		local name = player:get_player_name()
		local mod_def = x_player_bridge.get_module("mcl_cozy")

		mock_cozy.sit(nil, nil, player)
		assert.equal("sit", x_player_api.player_attached[name])
		mod_def:on_dieplayer(player)
		assert.is_nil(x_player_api.player_attached[name])

		mock_cozy.lay(nil, nil, player)
		assert.equal("lay", x_player_api.player_attached[name])
		mod_def:on_respawnplayer(player)
		assert.is_nil(x_player_api.player_attached[name])

		mock_cozy.sit(nil, nil, player)
		assert.equal("sit", x_player_api.player_attached[name])
		mod_def:on_leaveplayer(player)
		assert.is_nil(x_player_api.player_attached[name])

		-- Unrelated attachment must stay intact
		mock_cozy.sit(nil, nil, player)
		x_player_api.player_attached[name] = "boat"
		mod_def:on_dieplayer(player)
		mod_def:on_respawnplayer(player)
		mod_def:on_leaveplayer(player)
		assert.equal("boat", x_player_api.player_attached[name])
		x_player_api.player_attached[name] = nil
		mock_cozy.players[name] = nil

		-- Death with stale mcl_cozy entry must preserve death lay pose and clear cozy attachment
		mock_cozy.sit(nil, nil, player)
		assert.equal("sit", x_player_api.player_attached[name])
		player:set_hp(0)
		local dead_state = x_player_api.get_player_state(player)
		assert.equal("lay", dead_state.locomotion)
		assert.is_nil(x_player_api.player_attached[name])
		player:set_hp(20)
		mock_cozy.players[name] = nil

		-- Calling stand_up for a non-cozy attachment must not clobber attachment or animation
		x_player_api.set_animation(player, "hover", 30, true, nil, false)
		x_player_api.player_attached[name] = "boat"
		mock_cozy.stand_up(player)
		assert.equal("boat", x_player_api.player_attached[name])
		assert.equal("hover", x_player_api.get_animation(player).animation)
		x_player_api.player_attached[name] = nil
	end)

	it("loads i_have_hands integration when enabled and mod is present", function()
		reset_bridge_env()
		core._enabled_mods["i_have_hands"] = true

		dofile("init.lua")

		assert.is_true(x_player_bridge.is_module_active("i_have_hands"))
		local mod_def = x_player_bridge.get_module("i_have_hands")
		assert.is_not_nil(mod_def)
		assert.equal(70, mod_def.priority)
		assert.equal("x_player_bridge.enable_i_have_hands", mod_def.setting)
	end)

	it("detects carrying entity and evaluates action state as carry", function()
		reset_bridge_env()
		core._enabled_mods["i_have_hands"] = true

		dofile("init.lua")

		local player = mock_env.join_player("HandCarrier")
		player_api.set_model(player, "character.glb")

		core.register_entity("i_have_hands:held", {})

		-- Initially not carrying
		assert.is_false(x_player_bridge.is_carrying_block(player))
		local pstate = x_player_api.get_player_state(player)
		assert.is_nil(pstate.action)

		-- Attach i_have_hands:held entity
		local held = core.add_entity(player:get_pos(), "i_have_hands:held")
		held:set_attach(player, "Body", {x = 0, y = 4, z = -3.4}, {x = 0, y = math.rad(90), z = 0})

		assert.is_true(x_player_bridge.is_carrying_block(player))
		pstate = x_player_api.get_player_state(player)
		assert.equal("carry", pstate.action)
	end)

	it("applies correct dual-arm bone overrides with GLB and B3D coordinate parity", function()
		reset_bridge_env()
		core._enabled_mods["i_have_hands"] = true
		core.register_entity("i_have_hands:held", {})

		dofile("init.lua")

		local player = mock_env.join_player("DualArmCarrier")
		player_api.set_model(player, "character.glb")

		local held = core.add_entity(player:get_pos(), "i_have_hands:held")
		held:set_attach(player, "Body", {x = 0, y = 4, z = -3.4}, {x = 0, y = math.rad(90), z = 0})

		-- Step head tracking while carrying
		local sem_state = x_player_api.get_player_state(player)
		x_player_api.step_head_tracking(player, 0.05, sem_state)

		local proxies = x_player_api.get_visual_proxies(player)
		assert.is_not_nil(proxies)

		-- Verify GLB proxy bone overrides (Positive X elevates forward)
		local glb_r = proxies.glb:get_bone_override("Arm_Right")
		local glb_l = proxies.glb:get_bone_override("Arm_Left")
		assert.is_not_nil(glb_r)
		assert.is_not_nil(glb_l)
		assert.is_true(glb_r.rotation.absolute, "GLB right arm must be absolute to lock gait swinging")
		assert.is_true(glb_l.rotation.absolute, "GLB left arm must be absolute to lock gait swinging")
		assert.near(math.rad(118),  glb_r.rotation.vec.x, 0.01, "GLB right arm elevates forward (+X)")
		assert.near(-math.rad(4),   glb_r.rotation.vec.y, 0.01, "GLB right arm wide opening yaw (-Y)")
		assert.near(math.rad(6),    glb_r.rotation.vec.z, 0.01, "GLB right arm rolls palm inward (+Z)")
		assert.near(math.rad(118),  glb_l.rotation.vec.x, 0.01, "GLB left arm elevates forward (+X)")
		assert.near(math.rad(4),    glb_l.rotation.vec.y, 0.01, "GLB left arm wide opening yaw (+Y)")
		assert.near(-math.rad(6),   glb_l.rotation.vec.z, 0.01, "GLB left arm rolls palm inward (-Z)")

		-- Verify B3D proxy bone overrides (Negative X elevates forward, matching wider opening)
		local b3d_r = proxies.b3d:get_bone_override("Arm_Right")
		local b3d_l = proxies.b3d:get_bone_override("Arm_Left")
		assert.is_not_nil(b3d_r)
		assert.is_not_nil(b3d_l)
		assert.is_true(b3d_r.rotation.absolute, "B3D right arm must be absolute to lock gait swinging")
		assert.is_true(b3d_l.rotation.absolute, "B3D left arm must be absolute to lock gait swinging")
		assert.near(-math.rad(118), b3d_r.rotation.vec.x, 0.01, "B3D right arm elevates forward (-X)")
		assert.near(-math.rad(4),   b3d_r.rotation.vec.y, 0.01, "B3D right arm matches wider GLB opening (-Y)")
		assert.near(math.rad(6),    b3d_r.rotation.vec.z, 0.01, "B3D right arm rolls palm inward (+Z)")
		assert.near(-math.rad(118), b3d_l.rotation.vec.x, 0.01, "B3D left arm elevates forward (-X)")
		assert.near(math.rad(4),    b3d_l.rotation.vec.y, 0.01, "B3D left arm matches wider GLB opening (+Y)")
		assert.near(-math.rad(6),   b3d_l.rotation.vec.z, 0.01, "B3D left arm rolls palm inward (-Z)")

		-- Detach held entity (simulating placing down the container)
		held:set_detach()
		assert.is_false(x_player_bridge.is_carrying_block(player))

		-- Step head tracking after placing down: arms smoothly reset to 0
		x_player_api.step_head_tracking(player, 0.05, sem_state)
		local reset_r = proxies.glb:get_bone_override("Arm_Right")
		local reset_l = proxies.glb:get_bone_override("Arm_Left")
		assert.near(0, reset_r.rotation.vec.x, 0.01)
		assert.near(0, reset_r.rotation.vec.y, 0.01)
		assert.near(0, reset_r.rotation.vec.z, 0.01)
		assert.near(0, reset_l.rotation.vec.x, 0.01)
		assert.near(0, reset_l.rotation.vec.y, 0.01)
		assert.near(0, reset_l.rotation.vec.z, 0.01)
	end)

	it("cleans up carrying state on player death, respawn, and leave", function()
		reset_bridge_env()
		core._enabled_mods["i_have_hands"] = true
		core.register_entity("i_have_hands:held", {})

		dofile("init.lua")

		local player = mock_env.join_player("MortalCarrier")
		player_api.set_model(player, "character.glb")

		local held = core.add_entity(player:get_pos(), "i_have_hands:held")
		held:set_attach(player, "Body", {x = 0, y = 4, z = -3.4}, {x = 0, y = math.rad(90), z = 0})

		local sem_state = x_player_api.get_player_state(player)
		x_player_api.step_head_tracking(player, 0.05, sem_state)

		local proxies = x_player_api.get_visual_proxies(player)
		local glb_r = proxies.glb:get_bone_override("Arm_Right")
		assert.near(math.rad(118), glb_r.rotation.vec.x, 0.01)

		-- Simulate player death
		local mod_def = x_player_bridge.get_module("i_have_hands")
		mod_def:on_dieplayer(player)

		local dead_r = proxies.glb:get_bone_override("Arm_Right")
		assert.near(0, dead_r.rotation.vec.x, 0.01, "Death must reset arm overrides")

		-- Simulate respawn
		mod_def:on_respawnplayer(player)
		local respawn_r = proxies.glb:get_bone_override("Arm_Right")
		assert.near(0, respawn_r.rotation.vec.x, 0.01, "Respawn must reset arm overrides")

		-- Simulate leave
		mod_def:on_leaveplayer(player)
	end)

	it("skips i_have_hands integration when setting is disabled", function()
		reset_bridge_env()
		core._enabled_mods["i_have_hands"] = true
		core.settings:set_bool("x_player_bridge.enable_i_have_hands", false)

		dofile("init.lua")

		assert.is_false(x_player_bridge.is_module_active("i_have_hands"))
	end)

	-- Restore original environment
	core.get_current_modname = orig_get_modname
	core.get_modpath = orig_get_modpath
end)

local ok = framework.run()
if not ok then
	os.exit(1)
end
