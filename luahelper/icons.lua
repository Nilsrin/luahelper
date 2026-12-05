--[[
* LuaHelper - D3D8 Item Icon Texture Cache
* Loads and caches FFXI item bitmaps from Ashita's ResourceManager for ImGui rendering.
--]]

local ffi  = require('ffi');
local d3d8 = require('d3d8');

local icons = {
    ById   = {}, -- [itemId] = { texture = cdata, ptr = number } | false
    ByName = {}, -- [lowerName] = itemId | false
};

local d3d8_device = nil;

local function GetDevice()
    if d3d8_device == nil then
        d3d8_device = d3d8.get_device();
    end
    return d3d8_device;
end

local function CreateItemTexture(itemRes)
    if itemRes == nil or itemRes.Bitmap == nil then
        return nil;
    end
    local device = GetDevice();
    if device == nil then
        return nil;
    end

    local dx_texture_ptr = ffi.new('IDirect3DTexture8*[1]');
    local size = itemRes.ImageSize or -1;
    if size == 0 then
        size = -1;
    end

    local res = ffi.C.D3DXCreateTextureFromFileInMemoryEx(
        device,
        itemRes.Bitmap,
        size,
        0xFFFFFFFF,
        0xFFFFFFFF,
        1,
        0,
        ffi.C.D3DFMT_A8R8G8B8,
        ffi.C.D3DPOOL_MANAGED,
        ffi.C.D3DX_DEFAULT,
        ffi.C.D3DX_DEFAULT,
        0xFF000000,
        nil,
        nil,
        dx_texture_ptr
    );

    if res == ffi.C.S_OK and dx_texture_ptr[0] ~= nil then
        local texture = d3d8.gc_safe_release(ffi.cast('IDirect3DTexture8*', dx_texture_ptr[0]));
        return {
            texture = texture,
            ptr     = tonumber(ffi.cast('uint32_t', texture)),
        };
    end

    return nil;
end

-- Clean FFXI special glyphs in item descriptions using literal string:replace()
-- so bytes like 0x24 ('$') and 0x25 ('%') are never treated as Lua patterns.
function icons.CleanDescription(str)
    if not str or str == '' then
        return '';
    end
    return str
        :replace('\x81\x60', '~')
        :replace('\xEF\x1F', 'Fire Res')
        :replace('\xEF\x20', 'Ice Res')
        :replace('\xEF\x21', 'Wind Res')
        :replace('\xEF\x22', 'Earth Res')
        :replace('\xEF\x23', 'Ltng Res')
        :replace('\xEF\x24', 'Water Res')
        :replace('\xEF\x25', 'Light Res')
        :replace('\xEF\x26', 'Dark Res');
end

-- Escape '%' to '%%' for ImGui printf-style text calls.
function icons.EscapeImGuiText(str)
    if not str or str == '' then
        return '';
    end
    return str:replace('%', '%%');
end

function icons.EscapeDescription(str)
    return icons.EscapeImGuiText(icons.CleanDescription(str));
end

-- Resolve an item name to its numeric itemId (cached).
function icons.ResolveItemIdByName(name, knownId)
    if knownId and knownId > 0 then
        return knownId;
    end
    if type(name) ~= 'string' or name == '' then
        return nil;
    end

    local lower = string.lower(name);
    local cachedId = icons.ByName[lower];
    if cachedId ~= nil then
        return (cachedId ~= false) and cachedId or nil;
    end

    local resMgr = AshitaCore:GetResourceManager();
    if resMgr == nil then
        return nil;
    end

    local item = resMgr:GetItemByName(name, 0);
    if item == nil then
        local titleCase = name:gsub("(%a)([%w']*)", function(first, rest)
            return first:upper() .. rest;
        end);
        if titleCase ~= name then
            item = resMgr:GetItemByName(titleCase, 0);
        end
    end
    if item == nil then
        local fullTitle = name:gsub("(%a)([%w']*)", function(first, rest)
            return first:upper() .. rest:lower();
        end);
        if fullTitle ~= name then
            item = resMgr:GetItemByName(fullTitle, 0);
        end
    end

    if item ~= nil and item.Id and item.Id > 0 then
        icons.ByName[lower] = item.Id;
        return item.Id;
    end

    icons.ByName[lower] = false;
    return nil;
end

function icons.GetTextureById(itemId)
    if not itemId or itemId <= 0 then
        return nil;
    end

    local cached = icons.ById[itemId];
    if cached ~= nil then
        return (cached ~= false) and cached or nil;
    end

    local resMgr = AshitaCore:GetResourceManager();
    if resMgr == nil then
        return nil;
    end

    local tx = CreateItemTexture(resMgr:GetItemById(itemId));
    icons.ById[itemId] = tx or false;
    return tx;
end

-- Fast path for cards/rows: avoids ResourceManager:GetItemById() once cached.
function icons.GetTexture(name, knownId)
    local id = icons.ResolveItemIdByName(name, knownId);
    if not id then
        return nil;
    end
    return icons.GetTextureById(id);
end

-- Full visual lookup for tooltips (returns both texture and IItem resource).
function icons.GetItemVisual(name, knownId)
    local id = icons.ResolveItemIdByName(name, knownId);
    if not id then
        return nil, nil;
    end
    local resMgr = AshitaCore:GetResourceManager();
    local itemRes = resMgr and resMgr:GetItemById(id) or nil;
    return icons.GetTextureById(id), itemRes;
end

function icons.Clear()
    icons.ById = {};
    icons.ByName = {};
end

return icons;
