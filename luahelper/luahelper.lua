--[[
* LuaHelper - Ashita v4 Addon
* Visual in-game gearset viewer and editor for LuAshitacast .lua profiles.
--]]

addon.name    = 'LuaHelper';
addon.author  = 'LuaHelper';
addon.version = '0.1';
addon.desc    = 'Visual in-game browser and editor for LuAshitacast gearsets and rules.';
addon.link    = '';

require('common');

local jit = require('jit');
jit.off();

local chat      = require('chat');
local ui        = require('ui');
local icons     = require('icons');
local inventory = require('inventory');

local function PrintMessage(msg)
    print(chat.header(addon.name):append(chat.message(msg)));
end

local function PrintError(msg)
    print(chat.header(addon.name):append(chat.error(msg)));
end

-- =========================================================================
-- Lifecycle Events
-- =========================================================================
ashita.events.register('load', 'luahelper_load_cb', function()
    inventory.Scan(true);
    ui:Show();
    PrintMessage('Loaded. Use /lh (or /luahelper) to toggle the gearset viewer.');
end);

ashita.events.register('unload', 'luahelper_unload_cb', function()
    icons.Clear();
end);

ashita.events.register('d3d_present', 'luahelper_render_cb', function()
    ui:Render();
end);

-- =========================================================================
-- Slash Commands (/lh, /luahelper)
-- =========================================================================
ashita.events.register('command', 'luahelper_command_cb', function(e)
    local args = e.command:args();
    if #args == 0 then
        return;
    end

    local cmd = string.lower(args[1]);
    if cmd ~= '/lh' and cmd ~= '/luahelper' then
        return;
    end

    e.blocked = true;

    if #args == 1 then
        ui:Toggle();
        return;
    end

    local sub = string.lower(args[2]);
    if sub == 'show' or sub == 'open' then
        ui:Show();
    elseif sub == 'hide' or sub == 'close' then
        ui:Hide();
    elseif sub == 'reload' or sub == 'refresh' then
        ui:RefreshAll(false);
        PrintMessage('Reloaded LuAshitacast profiles and inventory.');
    elseif sub == 'current' or sub == 'job' then
        ui:RefreshAll(true);
        ui:Show();
    elseif sub == 'load' and args[3] then
        if ui:LoadByName(args[3]) then
            PrintMessage('Opened profile: ' .. args[3]);
        else
            PrintError('Could not find profile matching: ' .. args[3]);
        end
    else
        PrintMessage('Commands: /lh [show|hide|reload|current|load <profile>]');
    end
end);

