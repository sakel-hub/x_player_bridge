--- mcl_cozy integration module for x_player_bridge
--- Bridges mcl_cozy and mcl_decor sitting and laying states to x_player_api visual proxies.

local cozy_attached = {}

---Clear mcl_cozy-owned attachment state without clobbering unrelated attachments
---@param name string Player name
---@return boolean cleared Whether x_player_api.player_attached was cleared
local function clear_cozy_attached(name)
	local owned_action = cozy_attached[name]
	if not owned_action then
		return false
	end
	cozy_attached[name] = nil
	if x_player_api.player_attached[name] == owned_action then
		x_player_api.player_attached[name] = nil
		return true
	end
	return false
end

---Hook mcl_cozy functions to synchronize with x_player_api visual proxies and state machine
local function hook_mcl_cozy()
	local cozy = rawget(_G, "mcl_cozy")
	if not cozy or cozy._x_player_bridge_wrapped then
		return
	end

	-- Locomotion evaluator for mcl_cozy sitting/laying postures
	x_player_api.register_locomotion_evaluator(85, function(player, ctx)
		if not player or not player:is_player() then return nil end
		local name = player:get_player_name()
		local hp = (ctx and ctx.hp) or player:get_hp()
		if hp <= 0 then
			clear_cozy_attached(name)
			return nil
		end
		local cozy_entry = cozy.players and cozy.players[name]
		if cozy_entry then
			local action = cozy_entry[2] or "sit"
			if cozy_attached[name] ~= action or x_player_api.player_attached[name] ~= action then
				cozy_attached[name] = action
				x_player_api.player_attached[name] = action
			end
			return action
		end
		if cozy_attached[name] then
			local cleared = clear_cozy_attached(name)
			if cleared and player:get_attach() == nil then
				return "stand"
			end
		end
		return nil
	end)

	-- Hook mcl_cozy actions (sit, lay)
	local function hook_action(action_name)
		local orig_fn = cozy[action_name]
		if orig_fn then
			cozy[action_name] = function(pos, node, player)
				orig_fn(pos, node, player)
				if player and player:is_player() then
					local name = player:get_player_name()
					local cozy_entry = cozy.players and cozy.players[name]
					if cozy_entry then
						local actual_action = cozy_entry[2] or action_name
						cozy_attached[name] = actual_action
						x_player_api.player_attached[name] = actual_action
						x_player_api.set_animation(player, actual_action)
					end
				end
			end
		end
	end

	hook_action("sit")
	hook_action("lay")

	-- Hook mcl_cozy.stand_up
	local orig_stand_up = cozy.stand_up
	if orig_stand_up then
		cozy.stand_up = function(player)
			local is_valid_player = player and player:is_player()
			local name = is_valid_player and player:get_player_name() or nil
			local was_cozy = name ~= nil
				and (cozy_attached[name] ~= nil or (cozy.players and cozy.players[name] ~= nil))
			orig_stand_up(player)
			if is_valid_player and name then
				local cleared = clear_cozy_attached(name)
				if (cleared or was_cozy) and not x_player_api.player_attached[name]
						and player:get_attach() == nil then
					x_player_api.set_animation(player, "stand")
				end
			end
		end
	end

	-- Reconcile /sit and /lay chatcommands to invoke mcl_cozy when available
	if core.override_chatcommand then
		if core.registered_chatcommands["sit"] then
			core.override_chatcommand("sit", {
				description = "Sit down",
				func = function(name)
					local player = core.get_player_by_name(name)
					if not player then return end
					if cozy.sit then
						cozy.sit(nil, nil, player)
					else
						x_player_api.play_emote(player, "sit", -1)
					end
				end,
			})
		end
		if core.registered_chatcommands["lay"] then
			core.override_chatcommand("lay", {
				description = "Lie down",
				func = function(name)
					local player = core.get_player_by_name(name)
					if not player then return end
					if cozy.lay then
						cozy.lay(nil, nil, player)
					else
						x_player_api.play_emote(player, "lay", -1)
					end
				end,
			})
		end
	end

	cozy._x_player_bridge_wrapped = true
end

x_player_bridge.register_module("mcl_cozy", {
	description = "Bridges mcl_cozy and mcl_decor sitting and laying states to x_player_api visual proxies",
	any_mods = { "mcl_cozy" },
	setting = "x_player_bridge.enable_mcl_cozy",
	default_enabled = true,
	priority = 85,

	init = function()
		hook_mcl_cozy()
		return true
	end,

	on_leaveplayer = function(_self, player)
		if player and player:is_player() then
			clear_cozy_attached(player:get_player_name())
		end
	end,

	on_dieplayer = function(_self, player)
		if player and player:is_player() then
			clear_cozy_attached(player:get_player_name())
		end
	end,

	on_respawnplayer = function(_self, player)
		if player and player:is_player() then
			clear_cozy_attached(player:get_player_name())
		end
	end,
})
