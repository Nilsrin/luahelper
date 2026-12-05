--[[
* LuaHelper - Main ImGui Gearset Viewer & Slot Item Picker UI
* Modern Hxbars/XIUI-styled interface for browsing LuAshitacast gearsets,
* viewing FFXI item icons, checking live character inventory locations, and
* clicking any equipment slot to browse all equippable items for that job.
--]]

local bit       = require('bit');
local chat      = require('chat');
local imgui     = require('imgui');
local theme     = require('theme');
local icons     = require('icons');
local inventory = require('inventory');
local loader    = require('profile_loader');
local saver     = require('profile_saver');
local explainer = require('explainer');

local CHILD_BORDERS = ImGuiChildFlags_Borders or 1;
local CHILD_NONE    = ImGuiChildFlags_None or 0;

local PICKER_PAGE_SIZE = 50;
local LEVEL_CAPS = {
    { label = 'Any Lv', value = 0  },
    { label = 'Lv <= 75', value = 75 },
    { label = 'Lv <= 60', value = 60 },
    { label = 'Lv <= 50', value = 50 },
    { label = 'Lv <= 40', value = 40 },
    { label = 'Lv <= 30', value = 30 },
};

local ui = {
    IsOpen             = { true },
    Groups             = {},
    ScanError          = nil,
    SelectedGroupIdx   = 0,
    SelectedProfileIdx = 0,
    CurrentProfile     = nil,
    SelectedSetName    = nil,
    SelectedRuleId     = nil,
    SearchQuery        = { '' },
    ShowEmptySets      = { true },
    ViewMode           = 'grid', -- 'grid' | 'list'
    CollapsedCats      = {},
    Initialized        = false,
    StatusMessage      = nil,
    StatusIsError      = false,
    StatusUntil        = 0,

    -- Slot Item Picker popup state (tooltip-style list anchored at cursor)
    Picker = {
        IsOpen       = { false },
        PendingOpen  = false,
        AnchorX      = 0,
        AnchorY      = 0,
        SlotId       = nil,
        SetName      = nil,
        RuleId       = nil,
        RuleKey      = nil,
        JobId        = 0,       -- 0 = All Jobs, 1..22 = specific FFXI job
        Scope        = 'owned', -- 'owned' | 'ready' | 'all'
        MaxLevel     = 0,       -- 0 = Any
        Search       = { '' },
        Page         = 1,
        CacheKey     = nil,
        CachedItems  = {},
    },
};

-- =========================================================================
-- Helpers
-- =========================================================================
local function GetAvailSize()
    local a, b = imgui.GetContentRegionAvail();
    if type(a) == 'table' then
        return (a[1] or a.x or 600), (a[2] or a.y or 400);
    end
    return (a or 600), (b or 400);
end

local function TruncateText(text, maxChars)
    if type(text) ~= 'string' then return ''; end
    if #text <= maxChars then return text; end
    return text:sub(1, math.max(1, maxChars - 2)) .. '..';
end

local function FormatAugment(aug)
    if type(aug) == 'string' then
        return aug;
    elseif type(aug) == 'table' then
        local parts = {};
        for _, v in ipairs(aug) do
            if type(v) == 'string' and v ~= '' then
                table.insert(parts, v);
            end
        end
        return table.concat(parts, ', ');
    end
    return '';
end

local function GetStatusColor(status)
    if status == 'ready' then
        return theme.Colors.StatusReady;
    elseif status == 'storage' then
        return theme.Colors.StatusStorage;
    elseif status == 'missing' then
        return theme.Colors.StatusMissing;
    end
    return theme.Colors.StatusSpecial;
end

local function GetStatusShortLabel(status, primaryLoc, itemName)
    if status == 'ready' and primaryLoc then
        return primaryLoc.shortName;
    elseif status == 'storage' and primaryLoc then
        return primaryLoc.shortName;
    elseif status == 'missing' then
        return 'Missing';
    elseif status == 'special' then
        return string.lower(itemName or '') == 'remove' and 'Remove' or 'Displ.';
    end
    return '';
end

local function GetSelectedSet(self)
    local prof = self.CurrentProfile;
    if not prof or not prof.ok or not self.SelectedSetName then
        return nil;
    end
    for _, set in ipairs(prof.sets) do
        if set.name == self.SelectedSetName then
            return set;
        end
    end
    return nil;
end

local function GetSelectedRule(self)
    local prof = self.CurrentProfile;
    if not prof or not prof.ok or not self.SelectedRuleId or not prof.dynamicRules then
        return nil;
    end
    for _, rule in ipairs(prof.dynamicRules) do
        if rule.id == self.SelectedRuleId then
            return rule;
        end
    end
    return nil;
end

local function RecountSetSlots(setObj)
    local count = 0;
    for slotId = 1, 16 do
        local sd = setObj.slots[slotId];
        if sd and sd.items and #sd.items > 0 then
            count = count + 1;
        end
    end
    setObj.slotCount = count;
end

-- =========================================================================
-- Slot Item Picker Actions
-- =========================================================================
function ui:OpenSlotPicker(slotId)
    local prof = self.CurrentProfile;
    local selSet = GetSelectedSet(self);
    if not prof or not selSet or not slotId then
        return;
    end

    local mx, my = imgui.GetMousePos();
    if type(mx) == 'table' then
        my = mx[2] or mx.y or 0;
        mx = mx[1] or mx.x or 0;
    end

    local p = self.Picker;
    p.IsOpen[1]   = true;
    p.PendingOpen = true;
    p.AnchorX     = mx or 0;
    p.AnchorY     = my or 0;
    p.SlotId      = slotId;
    p.SetName     = selSet.name;
    p.RuleId      = nil;
    p.RuleKey     = nil;
    p.JobId       = prof.jobId or 0;
    p.MaxLevel    = prof.capLevel or 0;
    p.Search[1]   = '';
    p.Page        = 1;
    p.CacheKey    = nil;

    inventory.Scan(true);
end

function ui:OpenDynamicKeyPicker(ruleObj, entry)
    local prof = self.CurrentProfile;
    if not prof or not ruleObj or not entry or not entry.slotId then
        return;
    end

    local mx, my = imgui.GetMousePos();
    if type(mx) == 'table' then
        my = mx[2] or mx.y or 0;
        mx = mx[1] or mx.x or 0;
    end

    local p = self.Picker;
    p.IsOpen[1]   = true;
    p.PendingOpen = true;
    p.AnchorX     = mx or 0;
    p.AnchorY     = my or 0;
    p.SlotId      = entry.slotId;
    p.SetName     = nil;
    p.RuleId      = ruleObj.id;
    p.RuleKey     = entry.key;
    p.JobId       = prof.jobId or 0;
    p.MaxLevel    = prof.capLevel or 0;
    p.Search[1]   = '';
    p.Page        = 1;
    p.CacheKey    = nil;

    inventory.Scan(true);
end

function ui:AssignItemToDynamicKey(ruleId, keyName, itemName)
    local prof = self.CurrentProfile;
    if not prof or not prof.dynamicRules then return; end
    for _, rule in ipairs(prof.dynamicRules) do
        if rule.id == ruleId and rule.kind == 'lookup_table' then
            for _, entry in ipairs(rule.entries or {}) do
                if entry.key == keyName then
                    entry.itemName = itemName or '';
                    rule.isModified = true;
                    rule.dirtyKeys = rule.dirtyKeys or {};
                    rule.dirtyKeys[keyName] = true;
                    return;
                end
            end
        end
    end
end

function ui:AssignItemToSlot(slotId, itemName)
    local selSet = GetSelectedSet(self);
    if not selSet or not slotId then
        return;
    end

    if not itemName or itemName == '' then
        selSet.slots[slotId] = nil;
    else
        local newItems = { { name = itemName } };
        local existing = selSet.slots[slotId];

        -- Preserve existing level-sync fallback items on _Priority sets
        if selSet.isPriority and existing and existing.items and #existing.items > 1 then
            local newLower = string.lower(itemName);
            for i = 2, #existing.items do
                local fb = existing.items[i];
                if fb and fb.name and string.lower(fb.name) ~= newLower then
                    table.insert(newItems, fb);
                end
            end
        end

        selSet.slots[slotId] = {
            slotId   = slotId,
            slotName = loader.SlotNames[slotId],
            items    = newItems,
        };
    end

    selSet.isModified = true;
    selSet.dirtySlots = selSet.dirtySlots or {};
    selSet.dirtySlots[slotId] = true;
    RecountSetSlots(selSet);
end

function ui:CountUnsavedChanges()
    local prof = self.CurrentProfile;
    if not prof or not prof.ok then
        return 0;
    end
    local count = 0;
    for _, setObj in ipairs(prof.sets or {}) do
        if setObj.isModified and setObj.dirtySlots then
            for _, dirty in pairs(setObj.dirtySlots) do
                if dirty then
                    count = count + 1;
                end
            end
        end
    end
    for _, ruleObj in ipairs(prof.dynamicRules or {}) do
        if ruleObj.isModified and ruleObj.dirtyKeys then
            for _, dirty in pairs(ruleObj.dirtyKeys) do
                if dirty then
                    count = count + 1;
                end
            end
        end
    end
    return count;
end

function ui:SaveCurrentProfileWithBackup()
    local prof = self.CurrentProfile;
    if not prof or not prof.ok then
        self.StatusMessage = 'No valid profile is loaded to save.';
        self.StatusIsError = true;
        self.StatusUntil   = os.clock() + 8.0;
        return;
    end

    local ok, msg = saver.SaveWithBackup(prof);
    self.StatusMessage = msg;
    self.StatusIsError = not ok;
    self.StatusUntil   = os.clock() + 8.0;

    if ok then
        print(chat.header(addon.name or 'LuaHelper'):append(chat.message(msg)));
        -- Refresh discovered file list quietly so BACKUP<File>.lua is recognized without losing selection
        local curGroupName = self.Groups[self.SelectedGroupIdx] and self.Groups[self.SelectedGroupIdx].name;
        local curFileName  = prof.fileName;
        self.Groups, self.ScanError = loader.DiscoverProfiles();
        if curGroupName and curFileName then
            for gIdx, grp in ipairs(self.Groups) do
                if grp.name == curGroupName then
                    self.SelectedGroupIdx = gIdx;
                    for pIdx, pInfo in ipairs(grp.profiles) do
                        if pInfo.fileName == curFileName then
                            self.SelectedProfileIdx = pIdx;
                            break;
                        end
                    end
                    break;
                end
            end
        end
    else
        print(chat.header(addon.name or 'LuaHelper'):append(chat.error(msg)));
    end
end

function ui:GetPickerItems()
    local p = self.Picker;
    local key = string.format('%u:%u:%s:%u:%.2f',
        p.SlotId or 0,
        p.JobId or 0,
        p.Scope or 'owned',
        p.MaxLevel or 0,
        inventory.LastScan or 0
    );

    if p.CacheKey ~= key then
        p.CachedItems = inventory.GetEquippableItems(p.SlotId, p.JobId, p.Scope, p.MaxLevel);
        p.CacheKey = key;
        p.Page = 1;
    end

    return p.CachedItems;
end

-- =========================================================================
-- State Management & Profile Selection
-- =========================================================================
function ui:SelectProfile(groupIdx, profileIdx)
    local group = self.Groups[groupIdx];
    if not group or not group.profiles[profileIdx] then
        self.CurrentProfile = nil;
        self.SelectedSetName = nil;
        self.Picker.IsOpen[1] = false;
        return;
    end

    self.SelectedGroupIdx = groupIdx;
    self.SelectedProfileIdx = profileIdx;

    local prevSet  = self.SelectedSetName;
    local prevRule = self.SelectedRuleId;
    self.CurrentProfile  = loader.LoadProfile(group.profiles[profileIdx]);
    self.SelectedSetName = nil;
    self.SelectedRuleId  = nil;

    if self.CurrentProfile then
        if prevRule and self.CurrentProfile.dynamicRules then
            for _, rule in ipairs(self.CurrentProfile.dynamicRules) do
                if rule.id == prevRule then
                    self.SelectedRuleId = prevRule;
                    break;
                end
            end
        end
        if self.SelectedRuleId == nil and self.CurrentProfile.sets and #self.CurrentProfile.sets > 0 then
            if prevSet then
                for _, set in ipairs(self.CurrentProfile.sets) do
                    if set.name == prevSet then
                        self.SelectedSetName = prevSet;
                        break;
                    end
                end
            end
            if self.SelectedSetName == nil then
                self.SelectedSetName = self.CurrentProfile.sets[1].name;
            end
        elseif self.SelectedRuleId == nil and self.CurrentProfile.dynamicRules and #self.CurrentProfile.dynamicRules > 0 then
            self.SelectedRuleId = self.CurrentProfile.dynamicRules[1].id;
        end
    end

    -- Sync open picker to new profile's job automatically
    if self.Picker.IsOpen[1] and self.CurrentProfile then
        self.Picker.JobId    = self.CurrentProfile.jobId or 0;
        self.Picker.MaxLevel = self.CurrentProfile.capLevel or 0;
        self.Picker.SetName  = self.SelectedSetName;
        self.Picker.CacheKey = nil;
    end
end

function ui:SelectActiveCharacterJob()
    if #self.Groups == 0 then
        return false;
    end

    local pInfo = loader.GetActivePlayerInfo();
    local targetGroupIdx = 1;
    local targetProfileIdx = 1;

    if pInfo.isLoggedIn then
        local exactFolder = string.lower(pInfo.folderName);
        local namePrefix  = string.lower(pInfo.name) .. '_';
        local matchedGroup = nil;

        for idx, grp in ipairs(self.Groups) do
            local gLower = string.lower(grp.name);
            if gLower == exactFolder then
                matchedGroup = idx;
                break;
            elseif matchedGroup == nil and gLower:sub(1, #namePrefix) == namePrefix then
                matchedGroup = idx;
            end
        end

        if matchedGroup ~= nil then
            targetGroupIdx = matchedGroup;
            if pInfo.jobAbbr ~= '' then
                local jobLower = string.lower(pInfo.jobAbbr);
                for pIdx, prof in ipairs(self.Groups[targetGroupIdx].profiles) do
                    if string.lower(prof.name) == jobLower then
                        targetProfileIdx = pIdx;
                        break;
                    end
                end
            end
        end
    end

    self:SelectProfile(targetGroupIdx, targetProfileIdx);
    return true;
end

function ui:RefreshAll(selectCurrentChar)
    inventory.Scan(true);
    self.Groups, self.ScanError = loader.DiscoverProfiles();
    self.Picker.CacheKey = nil;

    if #self.Groups == 0 then
        self.SelectedGroupIdx = 0;
        self.SelectedProfileIdx = 0;
        self.CurrentProfile = nil;
        self.SelectedSetName = nil;
        return;
    end

    if selectCurrentChar or self.SelectedGroupIdx == 0 or not self.Groups[self.SelectedGroupIdx] then
        self:SelectActiveCharacterJob();
    else
        local grp = self.Groups[self.SelectedGroupIdx];
        local pIdx = self.SelectedProfileIdx;
        if not grp.profiles[pIdx] then
            pIdx = 1;
        end
        self:SelectProfile(self.SelectedGroupIdx, pIdx);
    end
end

function ui:LoadByName(query)
    if not self.Initialized then
        self:RefreshAll(true);
        self.Initialized = true;
    end
    if type(query) ~= 'string' or query == '' then
        return false;
    end

    local qLower = string.lower(query:gsub('%.lua$', ''));
    local searchOrder = {};
    if self.SelectedGroupIdx > 0 and self.Groups[self.SelectedGroupIdx] then
        table.insert(searchOrder, self.SelectedGroupIdx);
    end
    for idx = 1, #self.Groups do
        if idx ~= self.SelectedGroupIdx then
            table.insert(searchOrder, idx);
        end
    end

    for _, gIdx in ipairs(searchOrder) do
        local grp = self.Groups[gIdx];
        for pIdx, prof in ipairs(grp.profiles) do
            if string.lower(prof.name) == qLower or string.lower(grp.name .. '/' .. prof.name) == qLower then
                self:SelectProfile(gIdx, pIdx);
                self.IsOpen[1] = true;
                return true;
            end
        end
    end
    return false;
end

function ui:Show()
    self.IsOpen[1] = true;
    inventory.Scan(true);
    if not self.Initialized then
        self:RefreshAll(true);
        self.Initialized = true;
    end
end

function ui:Hide()
    self.IsOpen[1] = false;
    self.Picker.IsOpen[1] = false;
end

function ui:Toggle()
    if self.IsOpen[1] then
        self:Hide();
    else
        self:Show();
    end
end

-- =========================================================================
-- Rich Item Tooltips (xitools + Hxbars style)
-- =========================================================================
local function RenderSlotTooltip(slotId, slotData, jobAbbr)
    local slotName = loader.SlotNames[slotId] or 'Slot';
    local jobText = (jobAbbr and jobAbbr ~= '' and jobAbbr ~= 'ALL') and jobAbbr or 'All Jobs';

    if not slotData or #slotData.items == 0 then
        imgui.BeginTooltip();
        imgui.TextColored(theme.Colors.Gold, slotName .. ' — Empty Slot');
        imgui.TextDisabled('No item assigned in this gearset.');
        imgui.Spacing();
        imgui.TextColored(theme.Colors.Cyan, string.format('Click to browse %s %s items', jobText, slotName));
        imgui.EndTooltip();
        return;
    end

    local primary = slotData.items[1];
    local status, primaryLoc, allLocs, invItemId = inventory.LookupItem(primary.name);
    local tx, itemRes = icons.GetItemVisual(primary.name, invItemId);

    imgui.BeginTooltip();
    imgui.PushTextWrapPos(350);

    -- Top section: 44x44 icon + Name + Slot/Level
    if tx and tx.ptr then
        imgui.Image(tx.ptr, { 44, 44 });
        imgui.SameLine(0, 10);
    end

    imgui.BeginGroup();
    if itemRes and itemRes.Id then
        imgui.TextColored(theme.Colors.Gold, string.format('%s  [%u]', primary.name, itemRes.Id));
    else
        imgui.TextColored(theme.Colors.Gold, primary.name);
    end

    local subParts = { 'Slot: ' .. slotName };
    if itemRes and itemRes.Level and itemRes.Level > 0 then
        table.insert(subParts, 'Lv ' .. tostring(itemRes.Level));
    end
    imgui.TextColored(theme.Colors.SubHeader, table.concat(subParts, '  |  '));

    if itemRes and itemRes.Jobs and itemRes.Jobs > 0 then
        local jobsStr = inventory.FormatJobs(itemRes.Jobs);
        if jobsStr ~= '' then
            imgui.TextDisabled(jobsStr);
        end
    end
    imgui.EndGroup();

    -- Item description
    if itemRes and itemRes.Description and itemRes.Description[1] and itemRes.Description[1] ~= '' then
        imgui.Spacing();
        imgui.Separator();
        imgui.Spacing();
        imgui.TextColored(theme.Colors.Text, icons.EscapeDescription(itemRes.Description[1]));
    end

    -- Lua overrides (Augment / Bag / Priority)
    local augStr = FormatAugment(primary.augment);
    if augStr ~= '' or primary.augPath or primary.bag or primary.level then
        imgui.Spacing();
        imgui.Separator();
        imgui.Spacing();
        imgui.TextColored(theme.Colors.Header, 'Lua Rule Details:');
        if augStr ~= '' then
            imgui.TextColored(theme.Colors.GoldSoft, '  Augment: ' .. augStr);
        end
        if primary.augPath then
            local rankStr = primary.augRank and (' R' .. tostring(primary.augRank)) or '';
            imgui.TextColored(theme.Colors.GoldSoft, '  Path: ' .. tostring(primary.augPath) .. rankStr);
        end
        if primary.bag then
            imgui.TextColored(theme.Colors.Cyan, '  Preferred Bag: ' .. tostring(primary.bag));
        end
        if primary.level then
            imgui.TextColored(theme.Colors.SubHeader, '  Sync Level: ' .. tostring(primary.level));
        end
    end

    -- Inventory Locations
    imgui.Spacing();
    imgui.Separator();
    imgui.Spacing();
    if status == 'ready' or status == 'storage' then
        imgui.TextColored(theme.Colors.SubHeader, theme.Icons.Briefcase .. ' Character Locations:');
        for _, loc in ipairs(allLocs) do
            local col = loc.equippable and theme.Colors.StatusReady or theme.Colors.StatusStorage;
            local tag = loc.equippable and 'Equippable' or 'Storage';
            imgui.TextColored(col, string.format('  %s (x%u) - %s', loc.name, loc.count, tag));
        end
    elseif status == 'special' then
        imgui.TextColored(theme.Colors.StatusSpecial, 'Special directive: ' .. primary.name);
    else
        imgui.TextColored(theme.Colors.StatusMissing, theme.Icons.Warning .. ' Not found in character bags or wardrobes');
    end

    -- Priority Fallbacks
    if #slotData.items > 1 then
        imgui.Spacing();
        imgui.Separator();
        imgui.Spacing();
        imgui.TextColored(theme.Colors.Cyan, string.format('Priority List (%u items):', #slotData.items));
        for idx, pItem in ipairs(slotData.items) do
            local pStatus, pLoc = inventory.LookupItem(pItem.name);
            local pCol = GetStatusColor(pStatus);
            local locTxt = GetStatusShortLabel(pStatus, pLoc, pItem.name);
            local lvlTxt = pItem.level and (' [Lv' .. tostring(pItem.level) .. ']') or '';
            imgui.TextColored(pCol, string.format('  #%u  %s%s  (%s)', idx, pItem.name, lvlTxt, locTxt ~= '' and locTxt or 'Empty'));
        end
    end

    imgui.Spacing();
    imgui.Separator();
    imgui.TextColored(theme.Colors.Cyan, string.format('Click to browse %s %s items', jobText, slotName));

    imgui.PopTextWrapPos();
    imgui.EndTooltip();
end

local function RenderPickerItemTooltip(item, slotName)
    local tx = icons.GetTextureById(item.id);
    imgui.BeginTooltip();
    imgui.PushTextWrapPos(350);

    if tx and tx.ptr then
        imgui.Image(tx.ptr, { 44, 44 });
        imgui.SameLine(0, 10);
    end

    imgui.BeginGroup();
    imgui.TextColored(theme.Colors.Gold, string.format('%s  [%u]', item.name, item.id));
    imgui.TextColored(theme.Colors.SubHeader, string.format('Slot: %s  |  Lv %u', slotName, item.level or 0));
    local jobsStr = inventory.FormatJobs(item.jobs);
    if jobsStr ~= '' then
        imgui.TextDisabled(jobsStr);
    end
    imgui.EndGroup();

    if item.desc and item.desc ~= '' then
        imgui.Spacing();
        imgui.Separator();
        imgui.Spacing();
        imgui.TextColored(theme.Colors.Text, icons.EscapeImGuiText(item.desc));
    end

    imgui.Spacing();
    imgui.Separator();
    imgui.Spacing();
    if item.locations and #item.locations > 0 then
        imgui.TextColored(theme.Colors.SubHeader, theme.Icons.Briefcase .. ' Character Locations:');
        for _, loc in ipairs(item.locations) do
            local col = loc.equippable and theme.Colors.StatusReady or theme.Colors.StatusStorage;
            local tag = loc.equippable and 'Equippable' or 'Storage';
            imgui.TextColored(col, string.format('  %s (x%u) - %s', loc.name, loc.count, tag));
        end
    else
        imgui.TextColored(theme.Colors.TextMuted, 'Not currently owned in scanned containers.');
    end

    imgui.PopTextWrapPos();
    imgui.EndTooltip();
end

-- =========================================================================
-- Top Header Bar (Character + Profile Picker + Actions)
-- =========================================================================
function ui:RenderTopBar(availW)
    imgui.BeginGroup();

    -- App Title
    imgui.TextColored(theme.Colors.Gold, theme.Icons.App .. '  LuaHelper');
    imgui.SameLine(0, 6);
    imgui.TextDisabled('v' .. (addon.version or '0.1'));

    -- Character Folder Combo
    imgui.SameLine(0, 12);
    imgui.TextColored(theme.Colors.TextMuted, theme.Icons.Folder);
    imgui.SameLine(0, 5);
    imgui.SetNextItemWidth(128);
    local curGroup = self.Groups[self.SelectedGroupIdx];
    local groupPreview = curGroup and curGroup.displayName or '(No Profiles)';
    if imgui.BeginCombo('##CharGroupCombo', groupPreview, ImGuiComboFlags_None) then
        for idx, grp in ipairs(self.Groups) do
            local isSel = (idx == self.SelectedGroupIdx);
            local label = string.format('%s (%u)##grp_%u', grp.name, #grp.profiles, idx);
            if imgui.Selectable(label, isSel) and not isSel then
                self:SelectProfile(idx, 1);
            end
        end
        imgui.EndCombo();
    end

    -- Profile File Combo
    imgui.SameLine(0, 6);
    imgui.TextColored(theme.Colors.TextMuted, theme.Icons.File);
    imgui.SameLine(0, 5);
    imgui.SetNextItemWidth(118);
    local curProfInfo = curGroup and curGroup.profiles[self.SelectedProfileIdx] or nil;
    local profPreview = curProfInfo and curProfInfo.fileName or '(None)';
    if imgui.BeginCombo('##ProfileFileCombo', profPreview, ImGuiComboFlags_None) then
        if curGroup then
            for pIdx, prof in ipairs(curGroup.profiles) do
                local isSel = (pIdx == self.SelectedProfileIdx);
                if imgui.Selectable(prof.fileName .. '##prof_' .. pIdx, isSel) and not isSel then
                    self:SelectProfile(self.SelectedGroupIdx, pIdx);
                end
            end
        end
        imgui.EndCombo();
    end

    -- Detected Job Badge
    if self.CurrentProfile and self.CurrentProfile.jobAbbr and self.CurrentProfile.jobAbbr ~= '' then
        imgui.SameLine(0, 6);
        local lvlSuffix = self.CurrentProfile.capLevel and (' Lv' .. tostring(self.CurrentProfile.capLevel)) or '';
        imgui.TextColored(theme.Colors.Cyan, '[' .. self.CurrentProfile.jobAbbr .. lvlSuffix .. ']');
    end

    -- Right-side Quick Actions: Save and create backup + Current Job + Reload
    local dirtyCount = self:CountUnsavedChanges();
    local saveLabel = (dirtyCount > 0)
        and (theme.Icons.Save .. ' Save and create backup *##btn_save_backup')
        or  (theme.Icons.Save .. ' Save and create backup##btn_save_backup');
    local curJobLabel = theme.Icons.User .. ' Current Job##btn_curjob';
    local reloadLabel = theme.Icons.Refresh .. ' Reload##btn_reload';

    local saveBtnW   = theme.CalcButtonWidth(saveLabel, 22);
    local curJobBtnW = theme.CalcButtonWidth(curJobLabel, 22);
    local reloadBtnW = theme.CalcButtonWidth(reloadLabel, 22);
    local rightBlockW = saveBtnW + curJobBtnW + reloadBtnW + 12;

    local needSecondRow = (availW - rightBlockW) < 460;
    if not needSecondRow then
        imgui.SameLine(math.max(460, availW - rightBlockW));
    end

    if theme.SuccessButton(saveLabel, { saveBtnW, 24 }, dirtyCount > 0) then
        self:SaveCurrentProfileWithBackup();
    end
    if imgui.IsItemHovered() then
        local curFile = (self.CurrentProfile and self.CurrentProfile.fileName) or 'profile.lua';
        imgui.BeginTooltip();
        imgui.TextColored(theme.Colors.Gold, 'Save and create backup');
        imgui.Text(string.format('Moves current %s -> backups\\YYYY.MM.DD_HH.MM.SS %s', curFile, curFile));
        imgui.Text(string.format('and saves the updated configuration to %s.', curFile));
        if dirtyCount > 0 then
            imgui.Spacing();
            imgui.TextColored(theme.Colors.StatusStorage, string.format('%u unsaved slot change(s) pending.', dirtyCount));
        end
        imgui.EndTooltip();
    end

    imgui.SameLine(0, 6);
    if theme.StyledButton(curJobLabel, { curJobBtnW, 24 }, false) then
        self:RefreshAll(true);
    end
    if imgui.IsItemHovered() then
        imgui.BeginTooltip();
        imgui.Text('Jump to your currently logged-in character and main job profile.');
        imgui.EndTooltip();
    end

    imgui.SameLine(0, 6);
    if theme.StyledButton(reloadLabel, { reloadBtnW, 24 }, false) then
        self:RefreshAll(false);
    end
    if imgui.IsItemHovered() then
        imgui.BeginTooltip();
        imgui.Text('Reload profile .lua files from disk and refresh character inventory.');
        imgui.EndTooltip();
    end

    imgui.EndGroup();
end

local function GetSetOwnershipCounts(setObj)
    local readyCount, storageCount, missingCount = 0, 0, 0;
    if not setObj or not setObj.slots then
        return readyCount, storageCount, missingCount;
    end
    for slotId = 1, 16 do
        local slotData = setObj.slots[slotId];
        if slotData and slotData.items and #slotData.items > 0 then
            local status = inventory.LookupItem(slotData.items[1].name);
            if status == 'ready' then
                readyCount = readyCount + 1;
            elseif status == 'storage' then
                storageCount = storageCount + 1;
            elseif status == 'missing' then
                missingCount = missingCount + 1;
            end
        end
    end
    return readyCount, storageCount, missingCount;
end

local function GetDynamicRuleOwnershipCounts(ruleObj)
    local readyCount, storageCount, missingCount = 0, 0, 0;
    if not ruleObj or not ruleObj.entries then
        return readyCount, storageCount, missingCount;
    end
    for _, entry in ipairs(ruleObj.entries) do
        local status = inventory.LookupItem(entry.itemName);
        if status == 'ready' then
            readyCount = readyCount + 1;
        elseif status == 'storage' then
            storageCount = storageCount + 1;
        elseif status == 'missing' then
            missingCount = missingCount + 1;
        end
    end
    return readyCount, storageCount, missingCount;
end

local function CalcTextWidth(text)
    local w = imgui.CalcTextSize(text or '');
    if type(w) == 'table' then
        return w[1] or w.x or 0;
    end
    return w or 0;
end

function ui:ComputeSidebarWidth(availW)
    local minW = 215;
    local maxW = math.max(minW, math.min(460, math.floor((availW or 1000) * 0.45)));

    local prof = self.CurrentProfile;
    if not prof or not prof.ok then
        return minW;
    end

    local badgeW = math.max(CalcTextWidth('16/16'), CalcTextWidth('empty'));
    local maxBtnW = 0;

    local seenCats = {};
    for _, set in ipairs(prof.sets or {}) do
        local label = '   ' .. (set.icon or '') .. '  ' .. (set.displayName or '') .. '*';
        local needed = CalcTextWidth(label) + badgeW + 34;
        if needed > maxBtnW then
            maxBtnW = needed;
        end

        if set.category and not seenCats[set.category] then
            seenCats[set.category] = true;
            local meta = theme.GetCategoryMeta(set.category);
            local catHeader = string.format(' v  %s  %s (99)', meta.icon, set.category);
            local catNeed = CalcTextWidth(catHeader) + 20;
            if catNeed > maxBtnW then
                maxBtnW = catNeed;
            end
        end
    end

    if prof.dynamicRules and #prof.dynamicRules > 0 then
        local dynHeader = string.format(' v  %s  Dynamic Rules (99)', theme.Icons.Sliders);
        local dynHeadNeed = CalcTextWidth(dynHeader) + 20;
        if dynHeadNeed > maxBtnW then maxBtnW = dynHeadNeed; end
        for _, rule in ipairs(prof.dynamicRules) do
            local label = '   ' .. (rule.icon or '') .. '  ' .. (rule.displayName or '') .. '*';
            local needed = CalcTextWidth(label) + badgeW + 34;
            if needed > maxBtnW then
                maxBtnW = needed;
            end
        end
    end

    -- Add sidebar padding (left+right) + scrollbar allowance
    local desired = math.ceil(maxBtnW + 42);
    return math.max(minW, math.min(maxW, desired));
end

-- =========================================================================
-- Left Sidebar (Search + Categorized Gearset Browser)
-- =========================================================================
function ui:RenderSidebar(sidebarW, bodyH)
    imgui.BeginChild('LuaHelperSidebar', { sidebarW, bodyH }, CHILD_BORDERS);

    -- Search Filter
    local clearBtnW = math.max(26, theme.CalcButtonWidth('X', 14));
    local topInnerW = GetAvailSize();
    imgui.SetNextItemWidth(math.max(80, topInnerW - clearBtnW - 6));
    imgui.InputTextWithHint('##SetFilter', 'Filter sets...', self.SearchQuery, 64);
    imgui.SameLine(0, 4);
    if theme.StyledButton('X##clear_search', { clearBtnW, 22 }, false) then
        self.SearchQuery[1] = '';
    end

    imgui.Checkbox('Show empty sets', self.ShowEmptySets);

    imgui.Separator();
    imgui.Spacing();

    local prof = self.CurrentProfile;
    local hasAnySets = prof and prof.ok and prof.sets and #prof.sets > 0;
    local hasAnyDyn  = prof and prof.ok and prof.dynamicRules and #prof.dynamicRules > 0;
    if not hasAnySets and not hasAnyDyn then
        imgui.TextDisabled('No gearsets to display.');
        imgui.EndChild();
        return;
    end

    local queryLower = string.lower(self.SearchQuery[1] or '');
    local byCat = {};
    local filteredDynRules = {};
    local totalVisible = 0;

    for _, set in ipairs(prof.sets or {}) do
        local passEmpty = self.ShowEmptySets[1] or (set.slotCount > 0);
        local passSearch = (queryLower == '')
            or (string.lower(set.displayName):find(queryLower, 1, true) ~= nil)
            or (string.lower(set.category):find(queryLower, 1, true) ~= nil);

        if passEmpty and passSearch then
            if byCat[set.category] == nil then
                byCat[set.category] = {};
            end
            table.insert(byCat[set.category], set);
            totalVisible = totalVisible + 1;
        end
    end

    for _, rule in ipairs(prof.dynamicRules or {}) do
        local passSearch = (queryLower == '')
            or (string.lower(rule.displayName):find(queryLower, 1, true) ~= nil)
            or ('dynamic rules'):find(queryLower, 1, true) ~= nil;
        if not passSearch and rule.entries then
            for _, entry in ipairs(rule.entries) do
                if (entry.key and string.lower(entry.key):find(queryLower, 1, true))
                    or (entry.itemName and string.lower(entry.itemName):find(queryLower, 1, true))
                    or (entry.associatedWith and string.lower(entry.associatedWith):find(queryLower, 1, true)) then
                    passSearch = true;
                    break;
                end
            end
        end
        if passSearch then
            table.insert(filteredDynRules, rule);
            totalVisible = totalVisible + 1;
        end
    end

    if totalVisible == 0 then
        imgui.TextDisabled('No sets match filter.');
        imgui.EndChild();
        return;
    end

    imgui.BeginChild('SetListScroll', { 0, 0 }, CHILD_NONE);
    local scrollInnerW = GetAvailSize();
    local btnW = math.max(140, scrollInnerW - 2);

    for _, catName in ipairs(theme.CategoryOrder) do
        local catSets = byCat[catName];
        if catSets and #catSets > 0 then
            local meta = theme.GetCategoryMeta(catName);
            local isCollapsed = (self.CollapsedCats[catName] == true) and (queryLower == '');
            local arrow = isCollapsed and '>' or 'v';

            imgui.PushStyleColor(ImGuiCol_Button,        { 0.09, 0.11, 0.15, 0.65 });
            imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.14, 0.18, 0.25, 0.90 });
            imgui.PushStyleColor(ImGuiCol_ButtonActive,  { 0.17, 0.22, 0.30, 1.00 });
            imgui.PushStyleColor(ImGuiCol_Text,          meta.color);
            imgui.PushStyleVar(ImGuiStyleVar_ButtonTextAlign, { 0.0, 0.5 });

            local catLabel = string.format(' %s  %s  %s (%u)##cat_%s', arrow, meta.icon, catName, #catSets, catName);
            local catDesc  = explainer.GetCategoryDescription(catName);
            if imgui.Button(catLabel, { btnW, 24 }) then
                self.CollapsedCats[catName] = not isCollapsed;
            end
            imgui.PopStyleVar();
            imgui.PopStyleColor(4);

            if imgui.IsItemHovered() and catDesc ~= '' then
                imgui.BeginTooltip();
                imgui.PushTextWrapPos(260);
                imgui.TextColored(meta.color, catName);
                imgui.TextDisabled(icons.EscapeImGuiText(catDesc));
                imgui.PopTextWrapPos();
                imgui.EndTooltip();
            end

            if not isCollapsed then
                -- Small section explainer at the top of each category
                if catDesc ~= '' then
                    imgui.PushTextWrapPos(btnW - 6);
                    imgui.TextColored(theme.Colors.TextMuted, ' ' .. icons.EscapeImGuiText(catDesc));
                    imgui.PopTextWrapPos();
                    imgui.Spacing();
                end

                for _, set in ipairs(catSets) do
                    local isSelected = (self.SelectedSetName == set.name);
                    local readyCount, storageCount, missingCount = GetSetOwnershipCounts(set);
                    local hasMissing = (missingCount > 0);
                    local hasStorage = (not hasMissing) and (storageCount > 0);

                    imgui.PushID('nav_' .. set.name);

                    if hasMissing then
                        if isSelected then
                            imgui.PushStyleColor(ImGuiCol_Button,        { 0.44, 0.15, 0.18, 0.96 });
                            imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.52, 0.19, 0.22, 1.00 });
                            imgui.PushStyleColor(ImGuiCol_ButtonActive,  { 0.58, 0.22, 0.26, 1.00 });
                            imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.Gold);
                        else
                            imgui.PushStyleColor(ImGuiCol_Button,        { 0.32, 0.12, 0.14, 0.88 });
                            imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.44, 0.16, 0.19, 0.98 });
                            imgui.PushStyleColor(ImGuiCol_ButtonActive,  { 0.52, 0.20, 0.23, 1.00 });
                            imgui.PushStyleColor(ImGuiCol_Text,          { 1.00, 0.82, 0.82, 1.00 });
                        end
                    elseif hasStorage then
                        if isSelected then
                            imgui.PushStyleColor(ImGuiCol_Button,        { 0.42, 0.32, 0.11, 0.96 });
                            imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.50, 0.38, 0.15, 1.00 });
                            imgui.PushStyleColor(ImGuiCol_ButtonActive,  { 0.56, 0.43, 0.18, 1.00 });
                            imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.Gold);
                        else
                            imgui.PushStyleColor(ImGuiCol_Button,        { 0.32, 0.24, 0.09, 0.88 });
                            imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.43, 0.33, 0.13, 0.98 });
                            imgui.PushStyleColor(ImGuiCol_ButtonActive,  { 0.50, 0.39, 0.16, 1.00 });
                            imgui.PushStyleColor(ImGuiCol_Text,          { 1.00, 0.93, 0.72, 1.00 });
                        end
                    elseif isSelected then
                        imgui.PushStyleColor(ImGuiCol_Button,        theme.Colors.NavSelected);
                        imgui.PushStyleColor(ImGuiCol_ButtonHovered, theme.Colors.NavHover);
                        imgui.PushStyleColor(ImGuiCol_ButtonActive,  theme.Colors.NavActive);
                        imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.Gold);
                    else
                        imgui.PushStyleColor(ImGuiCol_Button,        theme.Colors.NavIdle);
                        imgui.PushStyleColor(ImGuiCol_ButtonHovered, theme.Colors.NavHover);
                        imgui.PushStyleColor(ImGuiCol_ButtonActive,  theme.Colors.NavActive);
                        imgui.PushStyleColor(ImGuiCol_Text,          set.slotCount > 0 and theme.Colors.Text or theme.Colors.TextMuted);
                    end

                    imgui.PushStyleVar(ImGuiStyleVar_ButtonTextAlign, { 0.0, 0.5 });
                    local bx, by = imgui.GetCursorScreenPos();
                    local editMark = set.isModified and '*' or '';
                    local displayLabel = '   ' .. set.icon .. '  ' .. set.displayName .. editMark .. '##setbtn';

                    if imgui.Button(displayLabel, { btnW, 27 }) then
                        self.SelectedSetName = set.name;
                        self.SelectedRuleId  = nil;
                        if self.Picker.IsOpen[1] then
                            self.Picker.SetName = set.name;
                        end
                    end
                    imgui.PopStyleVar();
                    imgui.PopStyleColor(4);

                    if imgui.IsItemHovered() and (hasMissing or hasStorage) then
                        imgui.BeginTooltip();
                        imgui.TextColored(theme.Colors.Gold, set.displayName);
                        if missingCount > 0 then
                            imgui.TextColored(theme.Colors.StatusMissing, string.format('%s %u missing piece(s)', theme.Icons.Warning, missingCount));
                        end
                        if storageCount > 0 then
                            imgui.TextColored(theme.Colors.StatusStorage, string.format('%s %u piece(s) in storage', theme.Icons.Briefcase, storageCount));
                        end
                        if readyCount > 0 then
                            imgui.TextColored(theme.Colors.StatusReady, string.format('%s %u ready to equip', theme.Icons.Check, readyCount));
                        end
                        imgui.EndTooltip();
                    end

                    local dl = imgui.GetWindowDrawList();
                    if dl then
                        if hasMissing then
                            dl:AddRect({ bx, by }, { bx + btnW, by + 27 }, imgui.GetColorU32({ 0.90, 0.30, 0.32, isSelected and 0.90 or 0.55 }), 4.0);
                        elseif hasStorage then
                            dl:AddRect({ bx, by }, { bx + btnW, by + 27 }, imgui.GetColorU32({ 0.95, 0.72, 0.24, isSelected and 0.90 or 0.55 }), 4.0);
                        end

                        if isSelected then
                            dl:AddRectFilled(
                                { bx, by + 3 },
                                { bx + 3, by + 24 },
                                imgui.GetColorU32(theme.Colors.Gold),
                                1.5
                            );
                        else
                            local stripeCol = hasMissing and theme.Colors.StatusMissing
                                or hasStorage and theme.Colors.StatusStorage
                                or set.accentColor;
                            dl:AddRectFilled(
                                { bx, by + 5 },
                                { bx + 3, by + 22 },
                                imgui.GetColorU32(stripeCol),
                                1.0
                            );
                        end

                        local countText = (set.slotCount > 0) and string.format('%u/16', set.slotCount) or 'empty';
                        local countCol  = hasMissing and theme.Colors.StatusMissing
                            or hasStorage and theme.Colors.StatusStorage
                            or (set.slotCount > 0 and theme.Colors.TextMuted or theme.Colors.TextDim);
                        local tw = CalcTextWidth(countText);
                        dl:AddText(
                            { bx + btnW - tw - 8, by + 6 },
                            imgui.GetColorU32(countCol),
                            countText
                        );
                    end

                    imgui.PopID();
                end
                imgui.Spacing();
            end
        end
    end

    -- Dynamic Rules Section (ElementalStaff, ElementalObi, Conditional Swaps)
    if #filteredDynRules > 0 then
        local dynCatName = 'Dynamic Rules';
        local isCollapsed = (self.CollapsedCats[dynCatName] == true) and (queryLower == '');
        local arrow = isCollapsed and '>' or 'v';
        local catDesc = 'Elemental staves, obis, and conditional item swaps driven by Lua logic.';

        imgui.PushStyleColor(ImGuiCol_Button,        { 0.09, 0.11, 0.15, 0.65 });
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.14, 0.18, 0.25, 0.90 });
        imgui.PushStyleColor(ImGuiCol_ButtonActive,  { 0.17, 0.22, 0.30, 1.00 });
        imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.Cyan);
        imgui.PushStyleVar(ImGuiStyleVar_ButtonTextAlign, { 0.0, 0.5 });

        local catLabel = string.format(' %s  %s  %s (%u)##cat_dynrules', arrow, theme.Icons.Sliders, dynCatName, #filteredDynRules);
        if imgui.Button(catLabel, { btnW, 24 }) then
            self.CollapsedCats[dynCatName] = not isCollapsed;
        end
        imgui.PopStyleVar();
        imgui.PopStyleColor(4);

        if imgui.IsItemHovered() then
            imgui.BeginTooltip();
            imgui.PushTextWrapPos(260);
            imgui.TextColored(theme.Colors.Cyan, dynCatName);
            imgui.TextDisabled(catDesc);
            imgui.PopTextWrapPos();
            imgui.EndTooltip();
        end

        if not isCollapsed then
            imgui.PushTextWrapPos(btnW - 6);
            imgui.TextColored(theme.Colors.TextMuted, ' ' .. catDesc);
            imgui.PopTextWrapPos();
            imgui.Spacing();

            for _, rule in ipairs(filteredDynRules) do
                local isSelected = (self.SelectedRuleId == rule.id);
                local readyCount, storageCount, missingCount = GetDynamicRuleOwnershipCounts(rule);
                local hasMissing = (missingCount > 0);
                local hasStorage = (not hasMissing) and (storageCount > 0);

                imgui.PushID('nav_' .. rule.id);

                if hasMissing then
                    if isSelected then
                        imgui.PushStyleColor(ImGuiCol_Button,        { 0.44, 0.15, 0.18, 0.96 });
                        imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.52, 0.19, 0.22, 1.00 });
                        imgui.PushStyleColor(ImGuiCol_ButtonActive,  { 0.58, 0.22, 0.26, 1.00 });
                        imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.Gold);
                    else
                        imgui.PushStyleColor(ImGuiCol_Button,        { 0.32, 0.12, 0.14, 0.88 });
                        imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.44, 0.16, 0.19, 0.98 });
                        imgui.PushStyleColor(ImGuiCol_ButtonActive,  { 0.52, 0.20, 0.23, 1.00 });
                        imgui.PushStyleColor(ImGuiCol_Text,          { 1.00, 0.82, 0.82, 1.00 });
                    end
                elseif hasStorage then
                    if isSelected then
                        imgui.PushStyleColor(ImGuiCol_Button,        { 0.42, 0.32, 0.11, 0.96 });
                        imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.50, 0.38, 0.15, 1.00 });
                        imgui.PushStyleColor(ImGuiCol_ButtonActive,  { 0.56, 0.43, 0.18, 1.00 });
                        imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.Gold);
                    else
                        imgui.PushStyleColor(ImGuiCol_Button,        { 0.32, 0.24, 0.09, 0.88 });
                        imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 0.43, 0.33, 0.13, 0.98 });
                        imgui.PushStyleColor(ImGuiCol_ButtonActive,  { 0.50, 0.39, 0.16, 1.00 });
                        imgui.PushStyleColor(ImGuiCol_Text,          { 1.00, 0.93, 0.72, 1.00 });
                    end
                elseif isSelected then
                    imgui.PushStyleColor(ImGuiCol_Button,        theme.Colors.NavSelected);
                    imgui.PushStyleColor(ImGuiCol_ButtonHovered, theme.Colors.NavHover);
                    imgui.PushStyleColor(ImGuiCol_ButtonActive,  theme.Colors.NavActive);
                    imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.Gold);
                else
                    imgui.PushStyleColor(ImGuiCol_Button,        theme.Colors.NavIdle);
                    imgui.PushStyleColor(ImGuiCol_ButtonHovered, theme.Colors.NavHover);
                    imgui.PushStyleColor(ImGuiCol_ButtonActive,  theme.Colors.NavActive);
                    imgui.PushStyleColor(ImGuiCol_Text,          theme.Colors.Text);
                end

                imgui.PushStyleVar(ImGuiStyleVar_ButtonTextAlign, { 0.0, 0.5 });
                local bx, by = imgui.GetCursorScreenPos();
                local editMark = rule.isModified and '*' or '';
                local displayLabel = '   ' .. rule.icon .. '  ' .. rule.displayName .. editMark .. '##rulebtn';

                if imgui.Button(displayLabel, { btnW, 27 }) then
                    self.SelectedRuleId  = rule.id;
                    self.SelectedSetName = nil;
                end
                imgui.PopStyleVar();
                imgui.PopStyleColor(4);

                if imgui.IsItemHovered() and (hasMissing or hasStorage) then
                    imgui.BeginTooltip();
                    imgui.TextColored(theme.Colors.Gold, rule.displayName);
                    if missingCount > 0 then
                        imgui.TextColored(theme.Colors.StatusMissing, string.format('%s %u missing piece(s)', theme.Icons.Warning, missingCount));
                    end
                    if storageCount > 0 then
                        imgui.TextColored(theme.Colors.StatusStorage, string.format('%s %u piece(s) in storage', theme.Icons.Briefcase, storageCount));
                    end
                    if readyCount > 0 then
                        imgui.TextColored(theme.Colors.StatusReady, string.format('%s %u ready to equip', theme.Icons.Check, readyCount));
                    end
                    imgui.EndTooltip();
                end

                local dl = imgui.GetWindowDrawList();
                if dl then
                    if hasMissing then
                        dl:AddRect({ bx, by }, { bx + btnW, by + 27 }, imgui.GetColorU32({ 0.90, 0.30, 0.32, isSelected and 0.90 or 0.55 }), 4.0);
                    elseif hasStorage then
                        dl:AddRect({ bx, by }, { bx + btnW, by + 27 }, imgui.GetColorU32({ 0.95, 0.72, 0.24, isSelected and 0.90 or 0.55 }), 4.0);
                    end

                    local stripeCol = isSelected and theme.Colors.Gold
                        or hasMissing and theme.Colors.StatusMissing
                        or hasStorage and theme.Colors.StatusStorage
                        or rule.accentColor;
                    dl:AddRectFilled(
                        { bx, by + (isSelected and 3 or 5) },
                        { bx + 3, by + (isSelected and 24 or 22) },
                        imgui.GetColorU32(stripeCol),
                        1.5
                    );

                    local countText = tostring(#(rule.entries or {}));
                    local countCol  = hasMissing and theme.Colors.StatusMissing
                        or hasStorage and theme.Colors.StatusStorage
                        or theme.Colors.TextMuted;
                    local tw = CalcTextWidth(countText);
                    dl:AddText(
                        { bx + btnW - tw - 8, by + 6 },
                        imgui.GetColorU32(countCol),
                        countText
                    );
                end

                imgui.PopID();
            end
            imgui.Spacing();
        end
    end

    imgui.EndChild();
    imgui.EndChild();
end

-- =========================================================================
-- Right Panel: Equipment 4x4 Paperdoll Grid View (Clickable Slot Buttons!)
-- =========================================================================
function ui:RenderGearGrid(selectedSet, panelW)
    local gap = 8;
    local cardW = math.max(138, math.floor((panelW - (gap * 3) - 8) / 4));
    local cardH = 74;
    local iconSize = 36;
    local maxNameChars = math.max(10, math.floor((cardW - iconSize - 26) / 6.8));
    local jobAbbr = self.CurrentProfile and self.CurrentProfile.jobAbbr or 'ALL';

    for row = 0, 3 do
        for col = 0, 3 do
            local idx = (row * 4) + col + 1;
            local slotId = loader.ScreenOrder[idx];
            local slotName = loader.SlotNames[slotId];
            local slotData = selectedSet.slots[slotId];
            local hasItem = (slotData ~= nil and #slotData.items > 0);
            local isPickerSlot = (self.Picker.IsOpen[1] and self.Picker.SlotId == slotId);

            local primary = hasItem and slotData.items[1] or nil;
            local status, primaryLoc, _, invItemId = 'empty', nil, nil, nil;
            local tx = nil;

            if primary then
                status, primaryLoc, _, invItemId = inventory.LookupItem(primary.name);
                if status ~= 'special' then
                    tx = icons.GetItemVisual(primary.name, invItemId);
                end
            end

            -- Card surface & border color by ownership / active picker selection
            local bgCol = hasItem and theme.Colors.BgSlot or theme.Colors.BgSlotEmpty;
            local borderCol = theme.Colors.BorderSubtle;
            if isPickerSlot then
                bgCol = theme.Colors.BgSlotHover;
                borderCol = theme.Colors.Gold;
            elseif status == 'ready' then
                borderCol = { 0.24, 0.56, 0.36, 0.75 };
            elseif status == 'storage' then
                borderCol = { 0.68, 0.50, 0.18, 0.80 };
            elseif status == 'missing' then
                borderCol = { 0.68, 0.24, 0.26, 0.80 };
            end

            imgui.PushID('slot_card_' .. slotId);
            imgui.PushStyleColor(ImGuiCol_ChildBg, bgCol);
            imgui.PushStyleColor(ImGuiCol_Border,  borderCol);
            imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 8, 7 });

            local flags = bit.bor(ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse);
            imgui.BeginChild('card', { cardW, cardH }, CHILD_BORDERS, flags);

            local ix, iy = imgui.GetCursorScreenPos();
            local dl = imgui.GetWindowDrawList();

            -- Full-card InvisibleButton so the entire slot is a crisp clickable button
            imgui.SetCursorPos({ 0, 0 });
            local clicked = imgui.InvisibleButton('##slot_btn', { cardW, cardH });
            local hovered = imgui.IsItemHovered();

            if hovered and dl then
                dl:AddRectFilled(
                    { ix - 8, iy - 7 },
                    { ix - 8 + cardW, iy - 7 + cardH },
                    imgui.GetColorU32({ 0.24, 0.34, 0.52, 0.28 }),
                    5.0
                );
                dl:AddRect(
                    { ix - 8, iy - 7 },
                    { ix - 8 + cardW, iy - 7 + cardH },
                    imgui.GetColorU32(theme.Colors.Gold),
                    5.0
                );
            end

            -- Icon box (left)
            if dl then
                dl:AddRectFilled(
                    { ix, iy + 8 },
                    { ix + iconSize + 4, iy + 8 + iconSize + 4 },
                    imgui.GetColorU32({ 0.05, 0.06, 0.08, 0.92 }),
                    4.0
                );
                dl:AddRect(
                    { ix, iy + 8 },
                    { ix + iconSize + 4, iy + 8 + iconSize + 4 },
                    imgui.GetColorU32(isPickerSlot and theme.Colors.Gold or theme.Colors.BorderDark),
                    4.0
                );
            end

            imgui.SetCursorScreenPos({ ix + 2, iy + 10 });
            if tx and tx.ptr then
                imgui.Image(tx.ptr, { iconSize, iconSize });
            else
                imgui.Dummy({ iconSize, iconSize });
                if dl then
                    local placeholder = hasItem and '?' or '+';
                    dl:AddText(
                        { ix + 15, iy + 20 },
                        imgui.GetColorU32(hovered and theme.Colors.Gold or theme.Colors.TextDim),
                        placeholder
                    );
                end
            end

            -- Text column (right of icon)
            imgui.SetCursorScreenPos({ ix + iconSize + 11, iy });
            imgui.BeginGroup();

            -- Line 1: Slot label + right-aligned location badge
            imgui.TextColored(isPickerSlot and theme.Colors.Gold or theme.Colors.TextMuted, string.upper(slotName));
            local locLabel = GetStatusShortLabel(status, primaryLoc, primary and primary.name);
            if locLabel ~= '' and dl then
                local lw = imgui.CalcTextSize(locLabel);
                if type(lw) == 'table' then lw = lw[1] or 24; end
                dl:AddText(
                    { ix + cardW - 16 - lw, iy },
                    imgui.GetColorU32(GetStatusColor(status)),
                    locLabel
                );
            end

            -- Line 2: Item name
            if primary then
                local nameCol = (status == 'missing') and { 0.96, 0.72, 0.72, 1.0 }
                    or (status == 'special') and theme.Colors.StatusSpecial
                    or theme.Colors.Text;
                imgui.TextColored(nameCol, TruncateText(primary.name, maxNameChars));
            else
                imgui.TextColored(hovered and theme.Colors.SubHeader or theme.Colors.TextDim, hovered and 'Browse...' or 'Empty');
            end

            -- Line 3: Priority / Augment / Bag meta tags
            if primary then
                local metaParts = {};
                if #slotData.items > 1 then
                    table.insert(metaParts, string.format('+%u prio', #slotData.items - 1));
                end
                if primary.augment or primary.augPath then
                    table.insert(metaParts, 'Aug');
                end
                if primary.bag then
                    table.insert(metaParts, tostring(primary.bag));
                end
                if #metaParts > 0 then
                    imgui.TextColored(theme.Colors.Cyan, table.concat(metaParts, ' • '));
                elseif primaryLoc then
                    imgui.TextDisabled(primaryLoc.name);
                else
                    imgui.TextDisabled(status == 'missing' and 'Not in bags' or '');
                end
            end

            imgui.EndGroup();

            if clicked then
                self:OpenSlotPicker(slotId);
            end

            if hovered then
                RenderSlotTooltip(slotId, slotData, jobAbbr);
            end

            imgui.EndChild();
            imgui.PopStyleVar();
            imgui.PopStyleColor(2);
            imgui.PopID();

            if col < 3 then
                imgui.SameLine(0, gap);
            end
        end
        if row < 3 then
            imgui.Spacing();
        end
    end
end

-- =========================================================================
-- Right Panel: Detailed 16-Slot Table View (Clickable Slot Rows!)
-- =========================================================================
function ui:RenderGearList(selectedSet)
    local jobAbbr = self.CurrentProfile and self.CurrentProfile.jobAbbr or 'ALL';
    local slotBtnW = math.max(70, theme.CalcButtonWidth('Range', 22));
    local tableFlags = bit.bor(
        ImGuiTableFlags_Borders,
        ImGuiTableFlags_RowBg,
        ImGuiTableFlags_ScrollY,
        ImGuiTableFlags_SizingStretchProp
    );

    if imgui.BeginTable('GearsetDetailTable', 5, tableFlags) then
        imgui.TableSetupColumn('Slot',             ImGuiTableColumnFlags_WidthFixed,   slotBtnW + 6);
        imgui.TableSetupColumn('Icon',             ImGuiTableColumnFlags_WidthFixed,   30);
        imgui.TableSetupColumn('Item',             ImGuiTableColumnFlags_WidthStretch, 2.2);
        imgui.TableSetupColumn('Notes / Priority', ImGuiTableColumnFlags_WidthStretch, 1.8);
        imgui.TableSetupColumn('Location',         ImGuiTableColumnFlags_WidthFixed,   116);
        imgui.TableHeadersRow();

        for _, slotId in ipairs(loader.ScreenOrder) do
            local slotName = loader.SlotNames[slotId];
            local slotData = selectedSet.slots[slotId];
            local hasItem = (slotData ~= nil and #slotData.items > 0);
            local primary = hasItem and slotData.items[1] or nil;
            local isPickerSlot = (self.Picker.IsOpen[1] and self.Picker.SlotId == slotId);

            local status, primaryLoc, _, invItemId = 'empty', nil, nil, nil;
            local tx = nil;
            if primary then
                status, primaryLoc, _, invItemId = inventory.LookupItem(primary.name);
                if status ~= 'special' then
                    tx = icons.GetItemVisual(primary.name, invItemId);
                end
            end

            imgui.TableNextRow(0, 26);

            -- Col 0: Clickable Slot Button
            imgui.TableNextColumn();
            if theme.StyledButton(slotName .. '##list_slot_' .. slotId, { slotBtnW, 23 }, isPickerSlot) then
                self:OpenSlotPicker(slotId);
            end
            if imgui.IsItemHovered() then
                RenderSlotTooltip(slotId, slotData, jobAbbr);
            end

            -- Col 1: Icon
            imgui.TableNextColumn();
            if tx and tx.ptr then
                imgui.Image(tx.ptr, { 22, 22 });
                if imgui.IsItemHovered() then
                    RenderSlotTooltip(slotId, slotData, jobAbbr);
                end
            else
                imgui.TextDisabled('-');
            end

            -- Col 2: Item Name (also clickable)
            imgui.TableNextColumn();
            local rowLabel = primary and (primary.name .. '##list_item_' .. slotId) or ('(Empty — Click to pick)##list_item_' .. slotId);
            local textCol = not primary and theme.Colors.TextDim
                or (status == 'missing') and theme.Colors.StatusMissing
                or theme.Colors.Text;
            imgui.PushStyleColor(ImGuiCol_Text, textCol);
            if imgui.Selectable(rowLabel, isPickerSlot) then
                self:OpenSlotPicker(slotId);
            end
            imgui.PopStyleColor();
            if imgui.IsItemHovered() then
                RenderSlotTooltip(slotId, slotData, jobAbbr);
            end

            -- Col 3: Notes / Priority / Augment
            imgui.TableNextColumn();
            if primary then
                local notes = {};
                if #slotData.items > 1 then
                    local fallbacks = {};
                    for i = 2, #slotData.items do
                        table.insert(fallbacks, slotData.items[i].name);
                    end
                    table.insert(notes, 'Fallback: ' .. table.concat(fallbacks, ' > '));
                end
                local aug = FormatAugment(primary.augment);
                if aug ~= '' then
                    table.insert(notes, 'Aug: ' .. aug);
                end
                if primary.bag then
                    table.insert(notes, 'Bag: ' .. tostring(primary.bag));
                end
                if #notes > 0 then
                    imgui.TextDisabled(table.concat(notes, ' | '));
                end
            end

            -- Col 4: Inventory Location
            imgui.TableNextColumn();
            if status == 'ready' and primaryLoc then
                imgui.TextColored(theme.Colors.StatusReady, theme.Icons.Check .. ' ' .. primaryLoc.name);
            elseif status == 'storage' and primaryLoc then
                imgui.TextColored(theme.Colors.StatusStorage, primaryLoc.name);
            elseif status == 'missing' then
                imgui.TextColored(theme.Colors.StatusMissing, theme.Icons.Warning .. ' Missing');
            elseif status == 'special' then
                imgui.TextColored(theme.Colors.StatusSpecial, primary.name);
            else
                imgui.TextColored(theme.Colors.TextDim, 'Empty');
            end
        end

        imgui.EndTable();
    end
end

-- =========================================================================
-- Dynamic Rule Viewer (ElementalStaff, ElementalObi, Conditional Swaps)
-- Shows each item with its icon, ownership status, and associated element/avatars/triggers
-- =========================================================================
local function RenderDynamicEntryTooltip(entry, ruleObj, jobAbbr)
    local status, _, allLocs, invItemId = inventory.LookupItem(entry.itemName);
    local tx, itemRes = icons.GetItemVisual(entry.itemName, invItemId);

    imgui.BeginTooltip();
    imgui.PushTextWrapPos(350);

    if tx and tx.ptr then
        imgui.Image(tx.ptr, { 44, 44 });
        imgui.SameLine(0, 10);
    end

    imgui.BeginGroup();
    if itemRes and itemRes.Id then
        imgui.TextColored(theme.Colors.Gold, string.format('%s  [%u]', entry.itemName, itemRes.Id));
    else
        imgui.TextColored(theme.Colors.Gold, entry.itemName);
    end
    local sub = string.format('Slot: %s', entry.slotName or 'Main');
    if itemRes and itemRes.Level and itemRes.Level > 0 then
        sub = sub .. '  |  Lv ' .. tostring(itemRes.Level);
    end
    imgui.TextColored(theme.Colors.SubHeader, sub);
    if itemRes and itemRes.Jobs and itemRes.Jobs > 0 then
        local jobsStr = inventory.FormatJobs(itemRes.Jobs);
        if jobsStr ~= '' then imgui.TextDisabled(jobsStr); end
    end
    imgui.EndGroup();

    -- Associated Context / Avatars / Condition
    imgui.Spacing();
    imgui.Separator();
    imgui.Spacing();
    if entry.key then
        imgui.TextColored(entry.accentColor or theme.Colors.Cyan, 'Key / Element: ' .. entry.key);
    end
    if entry.associatedWith and entry.associatedWith ~= '' then
        imgui.TextColored(theme.Colors.Header, 'Associated with: ' .. icons.EscapeImGuiText(entry.associatedWith));
    end

    -- Item Description
    if itemRes and itemRes.Description and itemRes.Description[1] and itemRes.Description[1] ~= '' then
        imgui.Spacing();
        imgui.Separator();
        imgui.Spacing();
        imgui.TextColored(theme.Colors.Text, icons.EscapeDescription(itemRes.Description[1]));
    end

    -- Inventory Locations
    imgui.Spacing();
    imgui.Separator();
    imgui.Spacing();
    if status == 'ready' or status == 'storage' then
        imgui.TextColored(theme.Colors.SubHeader, theme.Icons.Briefcase .. ' Character Locations:');
        for _, loc in ipairs(allLocs) do
            local col = loc.equippable and theme.Colors.StatusReady or theme.Colors.StatusStorage;
            local tag = loc.equippable and 'Equippable' or 'Storage';
            imgui.TextColored(col, string.format('  %s (x%u) - %s', loc.name, loc.count, tag));
        end
    else
        imgui.TextColored(theme.Colors.StatusMissing, theme.Icons.Warning .. ' Not found in character bags or wardrobes');
    end

    if ruleObj.kind == 'lookup_table' then
        imgui.Spacing();
        imgui.Separator();
        imgui.TextColored(theme.Colors.Cyan, string.format('Click to pick a %s %s item for %s', jobAbbr or 'All Jobs', entry.slotName or 'Main', entry.key or ''));
    end

    imgui.PopTextWrapPos();
    imgui.EndTooltip();
end

function ui:RenderDynamicRuleContent(selectedRule)
    local prof = self.CurrentProfile;
    local jobAbbr = prof and prof.jobAbbr or 'ALL';
    local isEditable = (selectedRule.kind == 'lookup_table');
    local readyCount, storageCount, missingCount = GetDynamicRuleOwnershipCounts(selectedRule);
    local totalEntries = #(selectedRule.entries or {});
    local availW = GetAvailSize();

    -- Banner Header
    imgui.BeginGroup();
    imgui.TextColored(selectedRule.accentColor, selectedRule.icon);
    imgui.SameLine(0, 8);
    imgui.TextColored(theme.Colors.Gold, selectedRule.displayName);

    imgui.SameLine(0, 10);
    local tag = selectedRule.slotName and ('[Dynamic • ' .. selectedRule.slotName .. ' Slot]') or '[Dynamic Swaps]';
    imgui.TextColored(theme.Colors.SubHeader, tag);

    if selectedRule.isModified then
        imgui.SameLine(0, 6);
        imgui.TextColored(theme.Colors.StatusStorage, '[Unsaved]');
    end
    if selectedRule.sourceLine then
        imgui.SameLine(0, 6);
        imgui.TextDisabled('Line ' .. tostring(selectedRule.sourceLine));
    end

    -- View Mode Toggle (Grid | List)
    local gridLabel = theme.Icons.Grid .. ' Grid##view_grid';
    local listLabel = theme.Icons.List .. ' List##view_list';
    local gridBtnW  = theme.CalcButtonWidth(gridLabel, 20);
    local listBtnW  = theme.CalcButtonWidth(listLabel, 20);
    local toggleW   = gridBtnW + listBtnW + 4;
    if availW > 420 then
        imgui.SameLine(math.max(280, availW - toggleW));
    else
        imgui.SameLine(0, 12);
    end
    if theme.StyledButton(gridLabel, { gridBtnW, 23 }, self.ViewMode == 'grid') then
        self.ViewMode = 'grid';
    end
    imgui.SameLine(0, 4);
    if theme.StyledButton(listLabel, { listBtnW, 23 }, self.ViewMode == 'list') then
        self.ViewMode = 'list';
    end
    imgui.EndGroup();

    -- Summary Strip
    imgui.TextDisabled(string.format('%u entries', totalEntries));
    if totalEntries > 0 then
        imgui.SameLine(0, 14);
        imgui.TextColored(theme.Colors.StatusReady, string.format('%s %u Ready', theme.Icons.Check, readyCount));
        if storageCount > 0 then
            imgui.SameLine(0, 12);
            imgui.TextColored(theme.Colors.StatusStorage, string.format('%s %u In Storage', theme.Icons.Briefcase, storageCount));
        end
        if missingCount > 0 then
            imgui.SameLine(0, 12);
            imgui.TextColored(theme.Colors.StatusMissing, string.format('%s %u Missing', theme.Icons.Warning, missingCount));
        end
    end
    if isEditable then
        imgui.SameLine(0, 16);
        imgui.TextDisabled('(Click any entry to swap item)');
    end

    -- Explainer Banner Card
    if selectedRule.explainer and selectedRule.explainer ~= '' then
        imgui.Spacing();
        local hasUsage = (selectedRule.usageSummary ~= nil and selectedRule.usageSummary ~= '');

        imgui.PushStyleColor(ImGuiCol_ChildBg, { 0.09, 0.12, 0.17, 0.92 });
        imgui.PushStyleColor(ImGuiCol_Border,  theme.Colors.BorderDark);
        imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 10, 7 });

        local childFlags = bit.bor(CHILD_BORDERS, ImGuiChildFlags_AutoResizeY or 0);
        local infoFlags  = bit.bor(ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse);
        imgui.BeginChild('DynExplainerBanner', { 0, 0 }, childFlags, infoFlags);

        local bx, by = imgui.GetCursorScreenPos();
        imgui.PushTextWrapPos(0);
        imgui.TextColored(theme.Colors.Text, icons.EscapeImGuiText(selectedRule.explainer));
        if hasUsage then
            imgui.TextColored(theme.Colors.Cyan, theme.Icons.Code .. ' Used in: ' .. icons.EscapeImGuiText(selectedRule.usageSummary));
        end
        imgui.PopTextWrapPos();

        local _, endY = imgui.GetCursorScreenPos();
        local dl = imgui.GetWindowDrawList();
        if dl then
            dl:AddRectFilled({ bx - 10, by - 7 }, { bx - 7, endY + 5 }, imgui.GetColorU32(selectedRule.accentColor), 2.0);
        end

        imgui.EndChild();
        imgui.PopStyleVar();
        imgui.PopStyleColor(2);
    end

    imgui.Spacing();
    imgui.Separator();
    imgui.Spacing();

    local innerW = GetAvailSize();

    if self.ViewMode == 'grid' then
        -- 2-Column Association Card Grid (spacious enough to show item + what it's associated with)
        imgui.BeginChild('DynGridScroll', { 0, 0 }, CHILD_NONE);
        local gap = 10;
        local cols = (innerW >= 540) and 2 or 1;
        local cardW = math.max(240, math.floor((innerW - (gap * (cols - 1)) - 10) / cols));
        local cardH = 78;
        local iconSize = 36;

        for idx, entry in ipairs(selectedRule.entries or {}) do
            local status, primaryLoc, _, invItemId = inventory.LookupItem(entry.itemName);
            local tx = icons.GetItemVisual(entry.itemName, invItemId);
            local isPickerTarget = (isEditable and self.Picker.IsOpen[1] and self.Picker.RuleId == selectedRule.id and self.Picker.RuleKey == entry.key);

            local bgCol = isPickerTarget and theme.Colors.BgSlotHover or theme.Colors.BgSlot;
            local borderCol = theme.Colors.BorderSubtle;
            if isPickerTarget then
                borderCol = theme.Colors.Gold;
            elseif status == 'ready' then
                borderCol = { 0.24, 0.56, 0.36, 0.78 };
            elseif status == 'storage' then
                borderCol = { 0.76, 0.56, 0.18, 0.85 };
            elseif status == 'missing' then
                borderCol = { 0.72, 0.24, 0.26, 0.85 };
            end

            imgui.PushID('dyn_card_' .. idx);
            imgui.PushStyleColor(ImGuiCol_ChildBg, bgCol);
            imgui.PushStyleColor(ImGuiCol_Border,  borderCol);
            imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 9, 8 });

            local flags = bit.bor(ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse);
            imgui.BeginChild('dcard', { cardW, cardH }, CHILD_BORDERS, flags);

            local ix, iy = imgui.GetCursorScreenPos();
            local dl = imgui.GetWindowDrawList();

            imgui.SetCursorPos({ 0, 0 });
            local clicked = imgui.InvisibleButton('##dyn_btn', { cardW, cardH });
            local hovered = imgui.IsItemHovered();

            if hovered and isEditable and dl then
                dl:AddRectFilled({ ix - 9, iy - 8 }, { ix - 9 + cardW, iy - 8 + cardH }, imgui.GetColorU32({ 0.24, 0.34, 0.52, 0.26 }), 5.0);
                dl:AddRect({ ix - 9, iy - 8 }, { ix - 9 + cardW, iy - 8 + cardH }, imgui.GetColorU32(theme.Colors.Gold), 5.0);
            end

            -- Left accent bar in element/rule color
            if dl then
                dl:AddRectFilled({ ix - 9, iy - 4 }, { ix - 6, iy - 8 + cardH - 4 }, imgui.GetColorU32(entry.accentColor or theme.Colors.Cyan), 1.5);
                dl:AddRectFilled({ ix, iy + 10 }, { ix + iconSize + 4, iy + 10 + iconSize + 4 }, imgui.GetColorU32({ 0.05, 0.06, 0.08, 0.92 }), 4.0);
                dl:AddRect({ ix, iy + 10 }, { ix + iconSize + 4, iy + 10 + iconSize + 4 }, imgui.GetColorU32(theme.Colors.BorderDark), 4.0);
            end

            imgui.SetCursorScreenPos({ ix + 2, iy + 12 });
            if tx and tx.ptr then
                imgui.Image(tx.ptr, { iconSize, iconSize });
            else
                imgui.Dummy({ iconSize, iconSize });
            end

            -- Text Column
            imgui.SetCursorScreenPos({ ix + iconSize + 12, iy });
            imgui.BeginGroup();

            -- Line 1: Element / Key (or Slot for conditional swap) + right-aligned bag location
            local headerLeft = entry.key
                and string.format('%s  %s (%s)', entry.icon or '', string.upper(entry.key), entry.slotName or 'Main')
                or  string.format('%s SLOT', string.upper(entry.slotName or 'Slot'));
            imgui.TextColored(entry.accentColor or theme.Colors.SubHeader, headerLeft);

            local locLabel = GetStatusShortLabel(status, primaryLoc, entry.itemName);
            if locLabel ~= '' and dl then
                local lw = CalcTextWidth(locLabel);
                dl:AddText({ ix + cardW - 18 - lw, iy }, imgui.GetColorU32(GetStatusColor(status)), locLabel);
            end

            -- Line 2: Item Name
            local nameCol = (status == 'missing') and { 0.98, 0.70, 0.70, 1.0 }
                or (status == 'storage') and { 1.00, 0.92, 0.58, 1.0 }
                or theme.Colors.Text;
            imgui.TextColored(nameCol, entry.itemName);

            -- Line 3: Associated With (e.g. "Ifrit, FireSpirit" or "Avatar: Carbuncle" or "Fire Day / Weather")
            if entry.associatedWith and entry.associatedWith ~= '' then
                local assocPrefix = (selectedRule.kind == 'conditional_swaps') and 'When: ' or 'For: ';
                imgui.TextColored(theme.Colors.TextMuted, assocPrefix .. icons.EscapeImGuiText(entry.associatedWith));
            end

            imgui.EndGroup();

            if clicked and isEditable then
                self:OpenDynamicKeyPicker(selectedRule, entry);
            end
            if hovered then
                RenderDynamicEntryTooltip(entry, selectedRule, jobAbbr);
            end

            imgui.EndChild();
            imgui.PopStyleVar();
            imgui.PopStyleColor(2);
            imgui.PopID();

            if cols == 2 and (idx % 2 == 1) and idx < totalEntries then
                imgui.SameLine(0, gap);
            elseif idx < totalEntries then
                imgui.Spacing();
            end
        end

        imgui.EndChild();
    else
        -- Detailed List Table View
        local tableFlags = bit.bor(
            ImGuiTableFlags_Borders,
            ImGuiTableFlags_RowBg,
            ImGuiTableFlags_ScrollY,
            ImGuiTableFlags_SizingStretchProp
        );

        if imgui.BeginTable('DynRuleDetailTable', 5, tableFlags) then
            imgui.TableSetupColumn(isEditable and 'Element / Key' or 'Slot', ImGuiTableColumnFlags_WidthFixed, 95);
            imgui.TableSetupColumn('Icon',            ImGuiTableColumnFlags_WidthFixed,   30);
            imgui.TableSetupColumn('Item',            ImGuiTableColumnFlags_WidthStretch, 1.8);
            imgui.TableSetupColumn('Associated With', ImGuiTableColumnFlags_WidthStretch, 2.2);
            imgui.TableSetupColumn('Location',        ImGuiTableColumnFlags_WidthFixed,   116);
            imgui.TableHeadersRow();

            for idx, entry in ipairs(selectedRule.entries or {}) do
                local status, primaryLoc, _, invItemId = inventory.LookupItem(entry.itemName);
                local tx = icons.GetItemVisual(entry.itemName, invItemId);

                imgui.TableNextRow(0, 26);

                imgui.TableNextColumn();
                if entry.key then
                    imgui.TextColored(entry.accentColor or theme.Colors.SubHeader, (entry.icon or '') .. ' ' .. entry.key);
                else
                    imgui.TextColored(theme.Colors.SubHeader, entry.slotName or '');
                end

                imgui.TableNextColumn();
                if tx and tx.ptr then
                    imgui.Image(tx.ptr, { 22, 22 });
                    if imgui.IsItemHovered() then RenderDynamicEntryTooltip(entry, selectedRule, jobAbbr); end
                end

                imgui.TableNextColumn();
                local itemCol = (status == 'missing') and theme.Colors.StatusMissing
                    or (status == 'storage') and theme.Colors.StatusStorage
                    or theme.Colors.Text;
                imgui.PushStyleColor(ImGuiCol_Text, itemCol);
                if isEditable then
                    if imgui.Selectable(entry.itemName .. '##dyn_row_' .. idx, false) then
                        self:OpenDynamicKeyPicker(selectedRule, entry);
                    end
                else
                    imgui.Text(entry.itemName);
                end
                imgui.PopStyleColor();
                if imgui.IsItemHovered() then RenderDynamicEntryTooltip(entry, selectedRule, jobAbbr); end

                imgui.TableNextColumn();
                imgui.TextDisabled(icons.EscapeImGuiText(entry.associatedWith or ''));

                imgui.TableNextColumn();
                if status == 'ready' and primaryLoc then
                    imgui.TextColored(theme.Colors.StatusReady, theme.Icons.Check .. ' ' .. primaryLoc.name);
                elseif status == 'storage' and primaryLoc then
                    imgui.TextColored(theme.Colors.StatusStorage, primaryLoc.name);
                else
                    imgui.TextColored(theme.Colors.StatusMissing, theme.Icons.Warning .. ' Missing');
                end
            end

            imgui.EndTable();
        end
    end
end

-- =========================================================================
-- Right Content Panel (Header + Ownership Summary + Grid/List Body)
-- =========================================================================
function ui:RenderContentArea(bodyH)
    imgui.BeginChild('LuaHelperContent', { 0, bodyH }, CHILD_BORDERS);

    local prof = self.CurrentProfile;
    if self.ScanError then
        imgui.TextColored(theme.Colors.StatusMissing, theme.Icons.Warning .. ' ' .. self.ScanError);
        imgui.EndChild();
        return;
    end

    if not prof then
        imgui.TextColored(theme.Colors.Header, 'No LuAshitacast profile selected.');
        imgui.Spacing();
        imgui.TextDisabled('Place job .lua files under config/addons/luashitacast/<CharName_ID>/ and click Reload.');
        imgui.EndChild();
        return;
    end

    if not prof.ok then
        imgui.TextColored(theme.Colors.StatusMissing, theme.Icons.Warning .. ' Failed to parse ' .. (prof.fileName or 'profile'));
        imgui.Spacing();
        imgui.PushTextWrapPos(0);
        imgui.TextColored(theme.Colors.Text, prof.error or 'Unknown error.');
        imgui.PopTextWrapPos();
        imgui.EndChild();
        return;
    end

    local selectedRule = GetSelectedRule(self);
    if selectedRule then
        self:RenderDynamicRuleContent(selectedRule);
        imgui.EndChild();
        return;
    end

    local selectedSet = GetSelectedSet(self);
    if not selectedSet then
        imgui.TextColored(theme.Colors.Header, prof.error or 'Select a gearset from the sidebar.');
        imgui.EndChild();
        return;
    end

    -- Calculate live ownership summary for selected set
    local readyCount, storageCount, missingCount = GetSetOwnershipCounts(selectedSet);

    local availW = GetAvailSize();

    -- Set Banner Header
    imgui.BeginGroup();
    imgui.TextColored(selectedSet.accentColor, selectedSet.icon);
    imgui.SameLine(0, 8);
    imgui.TextColored(theme.Colors.Gold, selectedSet.displayName);

    imgui.SameLine(0, 10);
    imgui.TextColored(theme.Colors.SubHeader, '[' .. selectedSet.category .. ']');

    if selectedSet.isPriority then
        imgui.SameLine(0, 6);
        imgui.TextColored(theme.Colors.Cyan, '[Priority]');
    end
    if selectedSet.isModified then
        imgui.SameLine(0, 6);
        imgui.TextColored(theme.Colors.StatusStorage, '[Unsaved]');
    end
    if selectedSet.sourceLine then
        imgui.SameLine(0, 6);
        imgui.TextDisabled('Line ' .. tostring(selectedSet.sourceLine));
    end

    -- View Mode Toggle (Grid | List) right-aligned with auto-fitted widths
    local gridLabel = theme.Icons.Grid .. ' Grid##view_grid';
    local listLabel = theme.Icons.List .. ' List##view_list';
    local gridBtnW  = theme.CalcButtonWidth(gridLabel, 20);
    local listBtnW  = theme.CalcButtonWidth(listLabel, 20);
    local toggleW   = gridBtnW + listBtnW + 4;
    if availW > 420 then
        imgui.SameLine(math.max(280, availW - toggleW));
    else
        imgui.SameLine(0, 12);
    end
    if theme.StyledButton(gridLabel, { gridBtnW, 23 }, self.ViewMode == 'grid') then
        self.ViewMode = 'grid';
    end
    imgui.SameLine(0, 4);
    if theme.StyledButton(listLabel, { listBtnW, 23 }, self.ViewMode == 'list') then
        self.ViewMode = 'list';
    end
    imgui.EndGroup();

    -- Summary Status Strip + Click Hint
    imgui.TextDisabled(string.format('%u / 16 slots', selectedSet.slotCount));
    if selectedSet.slotCount > 0 then
        imgui.SameLine(0, 14);
        imgui.TextColored(theme.Colors.StatusReady, string.format('%s %u Ready', theme.Icons.Check, readyCount));
        if storageCount > 0 then
            imgui.SameLine(0, 12);
            imgui.TextColored(theme.Colors.StatusStorage, string.format('%s %u In Storage', theme.Icons.Briefcase, storageCount));
        end
        if missingCount > 0 then
            imgui.SameLine(0, 12);
            imgui.TextColored(theme.Colors.StatusMissing, string.format('%s %u Missing', theme.Icons.Warning, missingCount));
        end
    end
    imgui.SameLine(0, 16);
    imgui.TextDisabled('(Click any slot to browse equippable gear)');

    -- Small Plain-English Explainer Card at the top of the gearset section
    if selectedSet.explainer and selectedSet.explainer ~= '' then
        imgui.Spacing();
        local hasUsage = (selectedSet.usageSummary ~= nil and selectedSet.usageSummary ~= '');

        imgui.PushStyleColor(ImGuiCol_ChildBg, { 0.09, 0.12, 0.17, 0.92 });
        imgui.PushStyleColor(ImGuiCol_Border,  theme.Colors.BorderDark);
        imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 10, 7 });

        local childFlags = bit.bor(CHILD_BORDERS, ImGuiChildFlags_AutoResizeY or 0);
        local infoFlags  = bit.bor(ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse);
        imgui.BeginChild('SetExplainerBanner', { 0, 0 }, childFlags, infoFlags);

        local bx, by = imgui.GetCursorScreenPos();

        imgui.PushTextWrapPos(0);
        imgui.TextColored(theme.Colors.Text, icons.EscapeImGuiText(selectedSet.explainer));
        if hasUsage then
            imgui.TextColored(theme.Colors.Cyan, theme.Icons.Code .. ' Used in: ' .. icons.EscapeImGuiText(selectedSet.usageSummary));
        else
            imgui.TextDisabled(theme.Icons.Code .. ' No direct EquipSet() rule detected in ' .. (prof.fileName or 'this profile') .. ' (may be equipped dynamically or unused).');
        end
        imgui.PopTextWrapPos();

        local _, endY = imgui.GetCursorScreenPos();
        local dl = imgui.GetWindowDrawList();
        if dl then
            dl:AddRectFilled(
                { bx - 10, by - 7 },
                { bx - 7, endY + 5 },
                imgui.GetColorU32(selectedSet.accentColor),
                2.0
            );
        end

        imgui.EndChild();
        imgui.PopStyleVar();
        imgui.PopStyleColor(2);
    end

    imgui.Spacing();
    imgui.Separator();
    imgui.Spacing();

    -- Main Set Body
    local innerW = GetAvailSize();
    if self.ViewMode == 'grid' then
        imgui.BeginChild('GearGridScroll', { 0, 0 }, CHILD_NONE);
        self:RenderGearGrid(selectedSet, innerW);
        imgui.EndChild();
    else
        self:RenderGearList(selectedSet);
    end

    imgui.EndChild();
end

-- =========================================================================
-- Slot Item Picker Popup (Compact tooltip-style list at mouse cursor)
-- Auto-closes once an item is picked, slot is cleared, or user clicks outside.
-- =========================================================================
function ui:RenderSlotPicker()
    local p = self.Picker;
    local popupId = 'LuaHelperSlotPickerPopup';

    if p.PendingOpen and p.SlotId then
        p.PendingOpen = false;
        imgui.SetNextWindowPos({ p.AnchorX + 10, p.AnchorY + 8 }, ImGuiCond_Always);
        imgui.OpenPopup(popupId);
    end

    if not p.SlotId then
        p.IsOpen[1] = false;
        return;
    end

    imgui.PushStyleColor(ImGuiCol_PopupBg, { 0.06, 0.08, 0.11, 0.98 });
    imgui.PushStyleColor(ImGuiCol_Border,  theme.Colors.GoldSoft);
    imgui.PushStyleVar(ImGuiStyleVar_PopupRounding, 6.0);
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 9, 8 });

    local ownedLabel = 'Owned##scope_owned';
    local readyLabel = 'Ready##scope_ready';
    local allDbLabel = 'All DB##scope_all';
    local ownedW = theme.CalcButtonWidth(ownedLabel, 18);
    local readyW = theme.CalcButtonWidth(readyLabel, 18);
    local allDbW = theme.CalcButtonWidth(allDbLabel, 18);
    local jobComboW = 76;
    local lvlComboW = 86;
    local popupW = math.max(390, ownedW + readyW + allDbW + jobComboW + lvlComboW + 24);

    if imgui.BeginPopup(popupId, ImGuiWindowFlags_AlwaysAutoResize) then
        p.IsOpen[1] = true;

        local slotId   = p.SlotId;
        local slotName = loader.SlotNames[slotId] or 'Slot';
        local jobLabel = (p.JobId and p.JobId > 0 and inventory.JobNames[p.JobId]) or 'All';
        local isDynPick = (p.RuleId ~= nil and p.RuleKey ~= nil);
        local selSet   = (not isDynPick) and GetSelectedSet(self) or nil;

        local curItemName = nil;
        if isDynPick then
            local selRule = GetSelectedRule(self);
            if selRule and selRule.entries then
                for _, entry in ipairs(selRule.entries) do
                    if entry.key == p.RuleKey then
                        curItemName = entry.itemName;
                        break;
                    end
                end
            end
        else
            local curSlotData = selSet and selSet.slots[slotId] or nil;
            curItemName = (curSlotData and curSlotData.items and curSlotData.items[1]) and curSlotData.items[1].name or nil;
        end
        local curLower = curItemName and string.lower(curItemName) or '';

        -- Query & filter items first so header can show live count
        local allMatching = self:GetPickerItems();
        local qLower = string.lower(p.Search[1] or '');
        local filtered = {};

        if qLower == '' then
            filtered = allMatching;
        else
            for _, item in ipairs(allMatching) do
                if item.nameLower:find(qLower, 1, true) or item.descLower:find(qLower, 1, true) then
                    table.insert(filtered, item);
                end
            end
        end

        -- Row 1: Compact Tooltip Header (Slot + Job + Count + Clear)
        local headerTitle = isDynPick and string.format('%s  %s (%s)', theme.Icons.Shirt, p.RuleKey, slotName)
            or string.format('%s  %s', theme.Icons.Shirt, slotName);
        imgui.TextColored(theme.Colors.Gold, headerTitle);
        imgui.SameLine(0, 6);
        imgui.TextColored(theme.Colors.Cyan, '[' .. jobLabel .. ']');
        imgui.SameLine(0, 6);
        imgui.TextDisabled(string.format('(%u)', #filtered));

        if curItemName and not isDynPick then
            local clearLabel = 'Clear##picker_clear_slot';
            local clearW = theme.CalcButtonWidth(clearLabel, 18);
            imgui.SameLine(math.max(180, popupW - clearW));
            if theme.StyledButton(clearLabel, { clearW, 20 }, false) then
                self:AssignItemToSlot(slotId, '');
                p.IsOpen[1] = false;
                imgui.CloseCurrentPopup();
            end
        end

        imgui.Separator();

        -- Row 2: Compact Scope Pills + Job & Lv Combos
        if theme.StyledButton(ownedLabel, { ownedW, 21 }, p.Scope == 'owned') then
            p.Scope = 'owned';
            p.CacheKey = nil;
        end
        imgui.SameLine(0, 4);
        if theme.StyledButton(readyLabel, { readyW, 21 }, p.Scope == 'ready') then
            p.Scope = 'ready';
            p.CacheKey = nil;
        end
        imgui.SameLine(0, 4);
        if theme.StyledButton(allDbLabel, { allDbW, 21 }, p.Scope == 'all') then
            p.Scope = 'all';
            p.CacheKey = nil;
        end

        imgui.SameLine(0, 8);
        imgui.SetNextItemWidth(jobComboW);
        if imgui.BeginCombo('##PickerJobCombo', jobLabel, ImGuiComboFlags_None) then
            if imgui.Selectable('All##job_0', p.JobId == 0) then
                p.JobId = 0;
                p.CacheKey = nil;
            end
            for jId = 1, 22 do
                local jAbbr = inventory.JobNames[jId];
                if jAbbr then
                    if imgui.Selectable(jAbbr .. '##job_' .. jId, p.JobId == jId) then
                        p.JobId = jId;
                        p.CacheKey = nil;
                    end
                end
            end
            imgui.EndCombo();
        end

        imgui.SameLine(0, 4);
        imgui.SetNextItemWidth(lvlComboW);
        local curCapLabel = (p.MaxLevel and p.MaxLevel > 0) and ('Lv<=' .. tostring(p.MaxLevel)) or 'Any Lv';
        if imgui.BeginCombo('##PickerLvlCombo', curCapLabel, ImGuiComboFlags_None) then
            for _, opt in ipairs(LEVEL_CAPS) do
                if imgui.Selectable(opt.label .. '##cap_' .. opt.value, p.MaxLevel == opt.value) then
                    p.MaxLevel = opt.value;
                    p.CacheKey = nil;
                end
            end
            imgui.EndCombo();
        end

        -- Row 3: Compact Search Bar
        local xBtnW = math.max(24, theme.CalcButtonWidth('X', 12));
        imgui.SetNextItemWidth(popupW - xBtnW - 4);
        if imgui.InputTextWithHint('##PickerSearch', 'Search name or stats (haste, eva, dex)...', p.Search, 96) then
            p.Page = 1;
        end
        imgui.SameLine(0, 4);
        if theme.StyledButton('X##picker_clear_search', { xBtnW, 21 }, false) then
            p.Search[1] = '';
            p.Page = 1;
        end

        imgui.Spacing();

        -- Pagination calculations
        local totalItems = #filtered;
        local totalPages = math.max(1, math.ceil(totalItems / PICKER_PAGE_SIZE));
        if p.Page > totalPages then p.Page = totalPages; end
        if p.Page < 1 then p.Page = 1; end

        local startIdx = (p.Page - 1) * PICKER_PAGE_SIZE + 1;
        local endIdx   = math.min(totalItems, startIdx + PICKER_PAGE_SIZE - 1);
        local pageCount = (totalItems > 0) and (endIdx - startIdx + 1) or 0;

        -- Compact auto-sized list height (fits few items tightly, scrolls cleanly up to 285px)
        if totalItems == 0 then
            imgui.TextColored(theme.Colors.TextMuted, string.format('No %s %s items found.', jobLabel, slotName));
            if p.Scope ~= 'all' then
                imgui.TextDisabled('Try "All DB" or clear your search.');
            end
        else
            local listH = math.min(285, math.max(36, pageCount * 28 + 6));
            local tableFlags = bit.bor(
                ImGuiTableFlags_RowBg,
                ImGuiTableFlags_ScrollY,
                ImGuiTableFlags_SizingStretchProp
            );
            local rowSelFlags = bit.bor(
                ImGuiSelectableFlags_SpanAllColumns or 2,
                ImGuiSelectableFlags_AllowOverlap or 16
            );

            if imgui.BeginTable('SlotPickerList', 3, tableFlags, { popupW, listH }) then
                imgui.TableSetupColumn('Icon', ImGuiTableColumnFlags_WidthFixed,   28);
                imgui.TableSetupColumn('Item', ImGuiTableColumnFlags_WidthStretch, 1.0);
                imgui.TableSetupColumn('Meta', ImGuiTableColumnFlags_WidthFixed,   96);

                for i = startIdx, endIdx do
                    local item = filtered[i];
                    local isCurrent = (curLower ~= '' and item.nameLower == curLower);
                    local isStorage = (item.status == 'storage');
                    local tx = icons.GetTextureById(item.id);

                    imgui.TableNextRow(0, 26);

                    -- Highlight items in storage with a warm yellow row tint
                    if isStorage and type(imgui.TableSetBgColor) == 'function' then
                        imgui.TableSetBgColor(
                            ImGuiTableBgTarget_RowBg1 or 2,
                            imgui.GetColorU32({ 0.38, 0.29, 0.08, 0.80 })
                        );
                    end

                    -- Col 0: Full-row clickable selectable + 22x22 icon
                    imgui.TableNextColumn();
                    if isStorage then
                        imgui.PushStyleColor(ImGuiCol_Header,        { 0.48, 0.36, 0.10, 0.90 });
                        imgui.PushStyleColor(ImGuiCol_HeaderHovered, { 0.54, 0.41, 0.13, 0.95 });
                        imgui.PushStyleColor(ImGuiCol_HeaderActive,  { 0.60, 0.46, 0.16, 1.00 });
                    end
                    if imgui.Selectable('##pick_row_' .. item.id, isCurrent, rowSelFlags, { 0, 24 }) then
                        if isDynPick then
                            self:AssignItemToDynamicKey(p.RuleId, p.RuleKey, item.name);
                        else
                            self:AssignItemToSlot(slotId, item.name);
                        end
                        p.IsOpen[1] = false;
                        imgui.CloseCurrentPopup();
                    end
                    if isStorage then
                        imgui.PopStyleColor(3);
                    end
                    local rowHovered = imgui.IsItemHovered();
                    if tx and tx.ptr then
                        imgui.SameLine(0, 0);
                        imgui.Image(tx.ptr, { 22, 22 });
                    end

                    -- Col 1: Item Name
                    imgui.TableNextColumn();
                    local nameCol = isCurrent and theme.Colors.Gold
                        or isStorage and { 1.00, 0.92, 0.58, 1.00 }
                        or (item.status == 'missing') and theme.Colors.TextMuted
                        or theme.Colors.Text;
                    imgui.TextColored(nameCol, item.name);

                    -- Col 2: Compact Level + Bag Tag
                    imgui.TableNextColumn();
                    if isStorage then
                        imgui.TextColored({ 0.92, 0.82, 0.50, 0.95 }, string.format('Lv%u', item.level or 0));
                    else
                        imgui.TextDisabled(string.format('Lv%u', item.level or 0));
                    end
                    imgui.SameLine(0, 6);
                    if item.status == 'ready' and item.primaryLoc then
                        imgui.TextColored(theme.Colors.StatusReady, item.primaryLoc.shortName);
                    elseif isStorage and item.primaryLoc then
                        imgui.TextColored(theme.Colors.StatusStorage, item.primaryLoc.shortName);
                    else
                        imgui.TextColored(theme.Colors.TextDim, '-');
                    end

                    if rowHovered then
                        RenderPickerItemTooltip(item, slotName);
                    end
                end

                imgui.EndTable();
            end
        end

        -- Compact pagination footer (only when > 50 results)
        if totalPages > 1 then
            local prevLabel = '< Prev##picker_prev';
            local nextLabel = 'Next >##picker_next';
            local prevW = theme.CalcButtonWidth(prevLabel, 16);
            local nextW = theme.CalcButtonWidth(nextLabel, 16);

            imgui.Separator();
            if theme.StyledButton(prevLabel, { prevW, 21 }, false) and p.Page > 1 then
                p.Page = p.Page - 1;
            end
            imgui.SameLine(0, 8);
            imgui.TextDisabled(string.format('%u / %u', p.Page, totalPages));
            imgui.SameLine(0, 8);
            if theme.StyledButton(nextLabel, { nextW, 21 }, false) and p.Page < totalPages then
                p.Page = p.Page + 1;
            end
        end

        imgui.EndPopup();
    else
        p.IsOpen[1] = false;
    end

    imgui.PopStyleVar(2);
    imgui.PopStyleColor(2);
end

-- =========================================================================
-- Footer Status Strip (File Path + Detected Rule Hooks)
-- =========================================================================
function ui:RenderFooter()
    if self.StatusMessage and os.clock() < (self.StatusUntil or 0) then
        local col = self.StatusIsError and theme.Colors.StatusMissing or theme.Colors.StatusReady;
        local ico = self.StatusIsError and theme.Icons.Warning or theme.Icons.Check;
        imgui.TextColored(col, ico .. ' ' .. icons.EscapeImGuiText(self.StatusMessage));
        return;
    end

    local prof = self.CurrentProfile;
    if not prof then
        imgui.TextDisabled('Use /lh or /luahelper to toggle this window.');
        return;
    end

    local relPath = prof.filePath or '';
    local idx = relPath:lower():find('config\\addons\\luashitacast\\', 1, true);
    if idx then
        relPath = relPath:sub(idx);
    end

    imgui.TextDisabled(string.format('%s  (%u lines, %u sets)', relPath, prof.lineCount or 0, prof.sets and #prof.sets or 0));

    if prof.ok and prof.handlers then
        local activeHooks = {};
        local order = { 'Default', 'Precast', 'Midcast', 'Weaponskill', 'Ability', 'Preshot', 'Midshot', 'Item' };
        for _, h in ipairs(order) do
            if prof.handlers[h] then
                table.insert(activeHooks, h);
            end
        end
        if #activeHooks > 0 then
            imgui.SameLine(0, 14);
            imgui.TextColored(theme.Colors.TextMuted, theme.Icons.Code .. ' Hooks: ' .. table.concat(activeHooks, ', '));
        end
    end
end

-- =========================================================================
-- Main Frame Render Entry
-- =========================================================================
function ui:Render()
    if not self.IsOpen[1] then
        return;
    end

    if not self.Initialized then
        self:RefreshAll(true);
        self.Initialized = true;
    else
        inventory.Scan(false);
    end

    theme.PushWindowStyle();
    imgui.SetNextWindowSize({ 1020, 620 }, ImGuiCond_FirstUseEver);
    imgui.SetNextWindowSizeConstraints({ 760, 460 }, { 2400, 1600 });

    local winFlags = bit.bor(ImGuiWindowFlags_NoCollapse);
    local title = string.format('%s v%s - Gearset Viewer###LuaHelperMainWindow', addon.name or 'LuaHelper', addon.version or '0.1');

    if imgui.Begin(title, self.IsOpen, winFlags) then
        local availW, availH = GetAvailSize();

        self:RenderTopBar(availW);
        imgui.Spacing();
        imgui.Separator();
        imgui.Spacing();

        local footerH = 26;
        local _, remainingH = GetAvailSize();
        local bodyH = math.max(200, remainingH - footerH - 8);
        local sidebarW = self:ComputeSidebarWidth(availW);

        self:RenderSidebar(sidebarW, bodyH);
        imgui.SameLine(0, 10);
        self:RenderContentArea(bodyH);

        imgui.Spacing();
        self:RenderFooter();

        -- Render compact tooltip-style Slot Item Picker popup inside main window ID scope
        self:RenderSlotPicker();
    end

    imgui.End();
    theme.PopWindowStyle();
end

return ui;
