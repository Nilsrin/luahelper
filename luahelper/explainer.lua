--[[
* LuaHelper - Plain-English Section & Gearset Explainer + Static Rule Analyzer
* Generates clear, human-friendly explanations for each category section and
* each individual gearset by combining FFXI / LuAshitacast domain knowledge
* with static analysis of the profile's actual EquipSet() handler rules.
--]]

local explainer = {};

-- =========================================================================
-- 1. Sidebar Category Section Explainers
-- =========================================================================
explainer.CategoryDescriptions = {
    ['Idle & Utility']    = 'Worn while standing idle, resting, running, or in town.',
    ['Precast & Haste']   = 'Swapped briefly at spell start to speed up casting (Fast Cast / Haste).',
    ['Elemental & Magic'] = 'Offensive magic sets for nukes, elemental potency, and magic bursts.',
    ['Healing & Buffs']   = 'Sets for Cures, Enhancing spells (Stoneskin, Phalanx), and buffs.',
    ['Enfeebling & Dark'] = 'Sets for debuffs (Sleep, Slow, Paralyze) and Dark Magic (Drain, Stun).',
    ['Melee & WS']        = 'Auto-attack (TP), ranged attack, SA/TA burst, and Weapon Skill sets.',
    ['Defense & Resist']  = 'Damage reduction (PDT/MDT/BDT), evasion, enmity, and elemental resists.',
    ['Pet & Avatar']      = 'Summoner & pet sets for Blood Pacts (Rage/Ward) and Perpetuation.',
    ['Other Sets']        = 'Job ability swaps (Steal, Flee, Hide) and specialized utility sets.',
};

function explainer.GetCategoryDescription(categoryName)
    return explainer.CategoryDescriptions[categoryName] or explainer.CategoryDescriptions['Other Sets'];
end

-- =========================================================================
-- 2. Known FFXI Weapon Skills & Job Abilities Dictionary
-- =========================================================================
local KNOWN_WEAPONSKILLS = {
    -- Dagger
    { pat = 'wasp',         name = 'Wasp Sting' },
    { pat = 'viper',        name = 'Viper Bite' },
    { pat = 'gust',         name = 'Gust Slash' },
    { pat = 'shadowstitch', name = 'Shadowstitch' },
    { pat = 'cyclone',      name = 'Cyclone' },
    { pat = 'energy',       name = 'Energy Steal / Drain' },
    { pat = 'dancing',      name = 'Dancing Edge' },
    { pat = 'shark',        name = 'Shark Bite' },
    { pat = 'evisc',        name = 'Evisceration' },
    { pat = 'mercy',        name = 'Mercy Stroke' },
    { pat = 'aeolian',      name = 'Aeolian Edge' },
    { pat = 'exenterator',  name = 'Exenterator' },
    { pat = 'rudra',        name = "Rudra's Storm" },
    -- Sword
    { pat = 'fast_?blade',  name = 'Fast Blade' },
    { pat = 'burning',      name = 'Burning Blade' },
    { pat = 'red_?lotus',   name = 'Red Lotus Blade' },
    { pat = 'flat_?blade',  name = 'Flat Blade' },
    { pat = 'shining',      name = 'Shining Blade' },
    { pat = 'seraph',       name = 'Seraph Blade' },
    { pat = 'circle',       name = 'Circle Blade' },
    { pat = 'spirits',      name = 'Spirits Within' },
    { pat = 'vorpal',       name = 'Vorpal Blade' },
    { pat = 'swift_?blade', name = 'Swift Blade' },
    { pat = 'savage',       name = 'Savage Blade' },
    { pat = 'chant',        name = 'Chant du Cygne' },
    -- Axe / Great Axe
    { pat = 'raging_?axe',  name = 'Raging Axe' },
    { pat = 'rampage',      name = 'Rampage' },
    { pat = 'decimation',   name = 'Decimation' },
    { pat = 'steel_?cyc',   name = 'Steel Cyclone' },
    { pat = 'raging_?rush', name = 'Raging Rush' },
    { pat = 'full_?break',  name = 'Full Break' },
    { pat = 'metatron',     name = 'Metatron Torment' },
    -- Katana / Great Katana
    { pat = 'blade_?jin',   name = 'Blade: Jin' },
    { pat = 'blade_?ku',    name = 'Blade: Ku' },
    { pat = 'blade_?ten',   name = 'Blade: Ten' },
    { pat = 'blade_?hi',    name = 'Blade: Hi' },
    { pat = 'blade_?shun',  name = 'Blade: Shun' },
    { pat = 'blade_?chi',   name = 'Blade: Chi' },
    { pat = 'blade_?ei',    name = 'Blade: Ei' },
    { pat = 'tachi',        name = 'Tachi Weapon Skill' },
    -- Scythe / Polearm / H2H / Club / Staff / Ranged
    { pat = 'guillotine',   name = 'Guillotine' },
    { pat = 'cross_?reap',  name = 'Cross Reaper' },
    { pat = 'penta',        name = 'Penta Thrust' },
    { pat = 'wheeling',     name = 'Wheeling Thrust' },
    { pat = 'impulse',      name = 'Impulse Drive' },
    { pat = 'asuran',       name = 'Asuran Fists' },
    { pat = 'raging_?fist', name = 'Raging Fists' },
    { pat = 'howling',      name = 'Howling Fist' },
    { pat = 'dragon_?kick', name = 'Dragon Kick' },
    { pat = 'sidewinder',   name = 'Sidewinder' },
    { pat = 'slug_?shot',   name = 'Slug Shot' },
    { pat = 'detonator',    name = 'Detonator' },
    { pat = 'arch_?arrow',  name = 'Arching Arrow' },
    { pat = 'hexastrike',   name = 'Hexa Strike' },
    { pat = 'black_?halo',  name = 'Black Halo' },
    { pat = 'spirit_?take', name = 'Spirit Taker' },
    { pat = 'ground_?stri', name = 'Ground Strike' },
    { pat = 'spinning_?sl', name = 'Spinning Slash' },
};

local KNOWN_ABILITIES = {
    steal     = 'Job Ability set for Steal — stacks Steal+ gear to improve success rate.',
    flee      = 'Job Ability set for Flee — equips gear that extends Flee movement duration.',
    hide      = 'Job Ability set for Hide — equips gear that improves Hide / drops enmity.',
    mug       = 'Job Ability set for Mug — stacks DEX/AGI or Mug+ gear.',
    sentinel  = 'Job Ability set for Sentinel — extends duration and adds enmity.',
    rampart   = 'Job Ability set for Rampart — boosts enmity and defense.',
    shieldbash = 'Job Ability set for Shield Bash — increases Shield Bash damage and stun.',
    chivalry  = 'Job Ability set for Chivalry — stacks MND to recover more MP.',
    provoke   = 'Job Ability set for Provoke — stacks Enmity+ to hold hate.',
    flash     = 'Enmity / Fast Cast set for Flash to spike hate and blind the target.',
    warcry    = 'Job Ability set for Warcry — extends Warcry duration.',
    berserk   = 'Job Ability set for Berserk.',
    aggressor = 'Job Ability set for Aggressor.',
    chakra    = 'Job Ability set for Chakra — stacks VIT to boost HP restored.',
    jump      = 'Job Ability set for Jump / High Jump.',
    charm     = 'Job Ability set for Charm — stacks CHR and Charm+.',
    reward    = 'Job Ability set for Reward — stacks MND and Pet Food potency.',
};

local HANDLER_FRIENDLY = {
    HandleDefault     = 'Idle / Engaged',
    HandleAbility     = 'Job Ability',
    HandleItem        = 'Item Use',
    HandlePrecast     = 'Precast',
    HandleMidcast     = 'Midcast',
    HandlePreshot     = 'Preshot',
    HandleMidshot     = 'Midshot',
    HandleWeaponskill = 'Weapon Skill',
    HandleCommand     = 'Command',
};

-- =========================================================================
-- 3. Static Lua Rule Analyzer (reads actual EquipSet calls & conditions)
-- =========================================================================
local function AddUnique(list, value)
    if not value or value == '' then return; end
    for _, v in ipairs(list) do
        if v == value then return; end
    end
    table.insert(list, value);
end

local function SummarizeConditionLine(cond)
    local hints = {};
    if not cond or cond == '' then return hints; end

    -- Action / Spell / Ability / WS names (exact equality or string.match)
    for name in cond:gmatch("Name%s*==%s*'([^']+)'") do
        AddUnique(hints, name);
    end
    for name in cond:gmatch('Name%s*==%s*"([^"]+)"') do
        AddUnique(hints, name);
    end
    for name in cond:gmatch("string%.match%([^,]+,%s*'([^']+)'%)") do
        AddUnique(hints, name);
    end
    for name in cond:gmatch('string%.match%([^,]+,%s*"([^"]+)"%)') do
        AddUnique(hints, name);
    end

    -- Skills & Spell Types
    for sk in cond:gmatch("Skill%s*==%s*'([^']+)'") do
        AddUnique(hints, sk);
    end
    for st in cond:gmatch("Type%s*==%s*'([^']+)'") do
        AddUnique(hints, st);
    end

    -- Ammo checks (e.g. Bloody Bolt)
    for am in cond:gmatch("ammo%s*==%s*'([^']+)'") do
        AddUnique(hints, 'Ammo: ' .. am);
    end
    for am in cond:gmatch('ammo%s*==%s*"([^"]+)"') do
        AddUnique(hints, 'Ammo: ' .. am);
    end

    -- Player Status & Movement
    for status in cond:gmatch("Status%s*==%s*'([^']+)'") do
        AddUnique(hints, status);
    end
    if cond:find('IsMoving%s*==%s*true') or cond:find('player%.IsMoving') then
        AddUnique(hints, 'Moving');
    end

    -- Sneak Attack / Trick Attack buffs
    local hasSA = (cond:find('sa%s*==%s*1') ~= nil) or (cond:find("Sneak Attack") ~= nil);
    local hasTA = (cond:find('ta%s*==%s*1') ~= nil) or (cond:find("Trick Attack") ~= nil);
    if hasSA and hasTA then
        AddUnique(hints, 'Sneak Attack + Trick Attack');
    elseif hasSA then
        AddUnique(hints, 'Sneak Attack');
    elseif hasTA then
        AddUnique(hints, 'Trick Attack');
    end

    -- Treasure Hunter & common mode toggles
    if cond:find('UseTHSet%s*==%s*1') or cond:find('TreasureHunter%s*==%s*true') then
        AddUnique(hints, 'Treasure Hunter ON');
    end
    if cond:find('MagicBurst%s*==%s*2') then
        AddUnique(hints, 'Magic Burst ON');
    end
    if cond:find('SorcRing%s*==%s*2') then
        AddUnique(hints, 'Sorcerer Ring ON');
    end
    if cond:find('Breath_Mode%s*==%s*1') then
        AddUnique(hints, 'Breath DT Mode');
    end
    if cond:find('Refresh_Mode%s*==%s*1') then
        AddUnique(hints, 'Refresh Override');
    end

    -- Town / Nation zones
    if cond:find('Bastok') then
        AddUnique(hints, 'Bastok Towns');
    elseif cond:find("San d") then
        AddUnique(hints, "San d'Oria Towns");
    elseif cond:find('Windurst') then
        AddUnique(hints, 'Windurst Towns');
    end

    -- Weather / Day element checks
    if cond:find('DayElement%s*==%s*action%.Element') then
        AddUnique(hints, 'Matching Day Element');
    end
    if cond:find('WeatherElement') then
        AddUnique(hints, 'Matching Weather');
    end

    -- Helper predicates (e.g. Sivvi Status.IsNuke / IsHeal / IsEnfeeble)
    if cond:find('IsNuke') then AddUnique(hints, 'Elemental Nukes'); end
    if cond:find('IsDrain') then AddUnique(hints, 'Drain / Aspir'); end
    if cond:find('IsHeal') then AddUnique(hints, 'Healing Spells'); end
    if cond:find('IsEnhancement') then AddUnique(hints, 'Enhancing Magic'); end
    if cond:find('IsEnfeeble') then AddUnique(hints, 'Enfeebling Magic'); end

    return hints;
end

-- Extract EquipSet references from a single non-comment code line
local function ExtractEquipSetRefs(codeLine)
    local refs = {};
    -- gFunc.EquipSet(sets.Foo) or Equip.Set(sets.Foo.Bar)
    for ref in codeLine:gmatch('EquipSet%s*%(%s*[Ss]ets%.([%w_%.]+)') do
        table.insert(refs, ref);
    end
    for ref in codeLine:gmatch('Equip%.Set%s*%(%s*[Ss]ets%.([%w_%.]+)') do
        table.insert(refs, ref);
    end
    -- gFunc.EquipSet('Foo') or gFunc.EquipSet("Foo")
    for ref in codeLine:gmatch("EquipSet%s*%(%s*'([^']+)'") do
        table.insert(refs, ref);
    end
    for ref in codeLine:gmatch('EquipSet%s*%(%s*"([^"]+)"') do
        table.insert(refs, ref);
    end
    return refs;
end

-- Scans profile source lines to discover which handlers & conditions equip each set.
-- Returns map: [lowerBaseSetName] = { { handler = 'HandleWeaponskill', friendly = 'Weapon Skill', triggers = { ... } }, ... }
function explainer.AnalyzeProfileRules(sourceLines)
    local usageMap = {};
    if not sourceLines or #sourceLines == 0 then
        return usageMap;
    end

    local currentHandler = nil;
    local blockDepth = 0; -- tracks nested blocks inside current handler
    local condStack = {}; -- stack of { depth = number, hints = { ... } }

    local function RecordUsage(refName, handlerName)
        if not refName or refName == '' or not handlerName then return; end
        local key = string.lower(refName:gsub('_Priority$', ''));
        if usageMap[key] == nil then
            usageMap[key] = {};
        end

        local activeHints = {};
        for _, entry in ipairs(condStack) do
            for _, h in ipairs(entry.hints) do
                AddUnique(activeHints, h);
            end
        end

        -- Merge with existing entry for the same handler
        local existing = nil;
        for _, u in ipairs(usageMap[key]) do
            if u.handler == handlerName then
                existing = u;
                break;
            end
        end

        if existing then
            for _, h in ipairs(activeHints) do
                AddUnique(existing.triggers, h);
            end
        else
            table.insert(usageMap[key], {
                handler  = handlerName,
                friendly = HANDLER_FRIENDLY[handlerName] or handlerName,
                triggers = activeHints,
            });
        end
    end

    local inBlockComment = false;
    for _, rawLine in ipairs(sourceLines) do
        local line = rawLine;

        -- Strip block comments coarsely
        if inBlockComment then
            local closePos = line:find(']]', 1, true);
            if closePos then
                line = line:sub(closePos + 2);
                inBlockComment = false;
            else
                line = '';
            end
        end
        local openBlock = line:find('--[[', 1, true);
        if openBlock then
            local closePos = line:find(']]', openBlock + 4, true);
            if closePos then
                line = line:sub(1, openBlock - 1) .. line:sub(closePos + 2);
            else
                line = line:sub(1, openBlock - 1);
                inBlockComment = true;
            end
        end
        -- Strip single-line comments
        local commentPos = line:find('--', 1, true);
        if commentPos then
            line = line:sub(1, commentPos - 1);
        end

        local trimmed = line:match('^%s*(.-)%s*$') or '';
        if trimmed ~= '' then
            -- Detect entering a profile handler function
            local h1 = trimmed:match('^profile%.(Handle%w+)%s*=%s*function');
            local h2 = trimmed:match('^local%s+function%s+(handle%w+)%s*%(');
            local detectedHandler = h1;
            if not detectedHandler and h2 then
                detectedHandler = 'H' .. h2:sub(2);
            end

            if detectedHandler then
                currentHandler = detectedHandler;
                blockDepth = 1;
                condStack = {};
            elseif currentHandler then
                -- Check for elseif / else at current depth
                local isElseIf = trimmed:match('^elseif%b()%s*then') or trimmed:match('^elseif%s+(.+)%s+then');
                local isElse   = trimmed:match('^else$') or trimmed:match('^else%s+');

                if isElseIf then
                    -- Replace top condition at current depth
                    if #condStack > 0 and condStack[#condStack].depth == blockDepth then
                        table.remove(condStack);
                    end
                    local condBody = trimmed:match('^elseif%s*(.-)%s*then') or trimmed;
                    table.insert(condStack, { depth = blockDepth, hints = SummarizeConditionLine(condBody) });
                elseif isElse then
                    if #condStack > 0 and condStack[#condStack].depth == blockDepth then
                        table.remove(condStack);
                    end
                    table.insert(condStack, { depth = blockDepth, hints = {} });
                else
                    -- Check for new `if ... then`
                    local ifCond = trimmed:match('^if%s*(.-)%s*then');
                    if ifCond then
                        blockDepth = blockDepth + 1;
                        table.insert(condStack, { depth = blockDepth, hints = SummarizeConditionLine(ifCond) });
                    elseif trimmed:match('^for%s+') or trimmed:match('^while%s+') or trimmed:match('function%s*%(') then
                        blockDepth = blockDepth + 1;
                    end
                end

                -- Record any EquipSet(...) calls on this line
                local refs = ExtractEquipSetRefs(trimmed);
                for _, ref in ipairs(refs) do
                    RecordUsage(ref, currentHandler);
                end

                -- Track `end` keywords closing blocks
                -- Handle single-line `if ... then ... end` as well as standalone `end`
                local endCount = 0;
                for _ in trimmed:gmatch('%f[%w_]end%f[^%w_]') do
                    endCount = endCount + 1;
                end
                for _ = 1, endCount do
                    while #condStack > 0 and condStack[#condStack].depth >= blockDepth do
                        table.remove(condStack);
                    end
                    blockDepth = blockDepth - 1;
                    if blockDepth <= 0 then
                        currentHandler = nil;
                        blockDepth = 0;
                        condStack = {};
                        break;
                    end
                end
            end
        end
    end

    return usageMap;
end

-- =========================================================================
-- 4. Individual Gearset Plain-English Explainer Builder
-- =========================================================================
local function DetectSaTaSuffix(lower)
    if lower:find('sata') then
        return ' with Sneak Attack + Trick Attack (SA+TA) active';
    elseif lower:find('_sa$') or lower:find('sa$') and not lower:find('savage') then
        return ' with Sneak Attack (SA) active';
    elseif lower:find('_ta$') or lower:find('ta$') and not lower:find('penta') and not lower:find('santa') then
        return ' with Trick Attack (TA) active';
    end
    return '';
end

local function BuildSetDescriptionFromName(setObj, usages)
    local name  = setObj.displayName or setObj.name or '';
    local lower = string.lower(name);

    -- Check specific SA / TA / SATA standalone buff sets
    if lower == 'sa' then
        return 'Sneak Attack buff set — stacks DEX while Sneak Attack is active before your hit lands.';
    elseif lower == 'ta' then
        return 'Trick Attack buff set — stacks AGI while Trick Attack is active to boost hate transfer and damage.';
    elseif lower == 'sata' then
        return 'Sneak Attack + Trick Attack set — balances DEX and AGI while both SA and TA are active.';
    end

    -- Check exact Job Ability sets
    if KNOWN_ABILITIES[lower] then
        return KNOWN_ABILITIES[lower];
    end

    -- Check known Weapon Skills (e.g. Dancing_Edge, EviscerationSA, Shark_Bite, Rampage, Savage Blade)
    for _, ws in ipairs(KNOWN_WEAPONSKILLS) do
        if lower:find(ws.pat) then
            local sata = DetectSaTaSuffix(lower);
            return string.format('Weapon Skill set specifically for %s%s.', ws.name, sata);
        end
    end

    -- Generic WS sets (e.g. WS_Default, WS_DefaultSA, WS_Acc, Weaponskills.Base)
    if lower:find('^ws') or lower:find('_ws') or lower:find('weaponskill') then
        local sata = DetectSaTaSuffix(lower);
        local extra = '';
        if lower:find('acc') then
            extra = ' (tuned for Accuracy)';
        elseif lower:find('default') or lower:find('base') then
            extra = ' — default fallback for Weapon Skills without a dedicated set';
        end
        return string.format('Weapon Skill set%s%s.', sata, extra);
    end

    -- Treasure Hunter sets
    if lower:find('^th') or lower:find('_th') or lower:find('treasure') then
        if lower:find('midshot') or lower:find('ranged') then
            return 'Ranged attack set with Treasure Hunter gear equipped to apply TH from a distance.';
        end
        return 'Treasure Hunter set — swaps in TH+ pieces to improve monster drop rates.';
    end

    -- Ranged / Preshot / Midshot
    if lower:find('preshot') then
        return 'Preshot set — equipped as you start a ranged attack to speed up aiming (Snapshot/Rapid Shot).';
    elseif lower:find('rangedint') then
        return 'Ranged INT set — stacks INT on ranged shots (commonly for Bloody Bolt drain accuracy & potency).';
    elseif lower:find('midshot') or lower:find('ranged') then
        return 'Midshot set — equipped when your ranged attack fires for Ranged Accuracy & Attack.';
    end

    -- Engaged / TP sets
    if lower:find('^tp') or lower:find('_tp') or lower:find('engaged') or lower:find('melee') then
        if lower:find('eva') then
            return 'Engaged melee (TP) set focused on maximum Evasion to avoid physical hits.';
        elseif lower:find('acc') then
            return 'Engaged melee (TP) set focused on Accuracy for high-evasion targets.';
        elseif lower:find('dt') or lower:find('pdt') or lower:find('tank') then
            return 'Defensive engaged melee (TP) set balancing damage reduction and TP gain.';
        elseif lower:find('dw') then
            return 'Dual Wield engaged melee (TP) set for faster attack speed.';
        end
        return 'Standard engaged melee (TP) set — worn while auto-attacking to build TP quickly.';
    end

    -- Precast / Fast Cast / Haste
    if lower:find('precast') or lower:find('fastcast') or lower:find('fast_cast') then
        return 'Precast set — equipped briefly the moment you start casting to reduce spell cast time.';
    elseif lower:find('haste') then
        return 'Haste / recast set — stacks Haste gear to shorten spell recast timers.';
    end

    -- Elemental / Nuke / Magic Burst
    if lower:find('elem') or lower:find('nuke') or lower:find('magicburst') or lower:find('magic_burst') then
        if lower:find('enmity') then
            return 'Elemental Magic nuking set tuned with Enmity- gear to avoid pulling hate.';
        elseif lower:find('acc') then
            return 'Elemental Magic set focused on Magic Accuracy / Elemental Skill for high-resist targets.';
        elseif lower:find('burst') then
            return 'Magic Burst set — swaps in Magic Burst damage/accuracy gear when bursting a Skillchain.';
        elseif lower:find('mid') then
            return 'Balanced Elemental Magic set trading a bit of raw damage for extra Magic Accuracy.';
        end
        return 'Elemental Magic nuking set — stacks Magic Attack Bonus (MAB) and INT for spell damage.';
    end

    -- Specific Elements (Fire, Water, Ice, Wind, Earth, Thunder, Light, Dark)
    if setObj.element then
        if setObj.category == 'Defense & Resist' then
            if lower:find('kb') then
                return 'Defensive set tuned for King Behemoth — stacks Lightning and Stun resistance.';
            end
            return string.format('%s Resistance set — mitigates %s-elemental damage and debuffs.', setObj.element, setObj.element);
        end
        return string.format('%s elemental set — used for %s spells and affinity bonuses.', setObj.element, setObj.element);
    end

    -- Healing / Enhancing / Stoneskin / Enfeebling / Dark
    if lower:find('stoneskin') then
        return 'Stoneskin set — stacks MND and Enhancing Magic Skill to maximize damage absorbed.';
    elseif lower:find('cure') or lower:find('heal') then
        return 'Healing Magic set — stacks Cure Potency, MND, and Enmity- for Cure spells.';
    elseif lower:find('enhanc') or lower:find('aquaveil') or lower:find('phalanx') then
        return 'Enhancing Magic set — boosts buff duration and potency (Phalanx, Barspells, etc.).';
    elseif lower:find('sneak') or lower:find('invis') then
        return 'Utility spell set — swaps in gear that extends Sneak / Invisible duration.';
    elseif lower:find('stun') then
        return 'Dark Magic Stun set — maximizes Fast Cast / Haste and Magic Accuracy for instant Stuns.';
    elseif lower:find('dark') or lower:find('drain') or lower:find('aspir') then
        return 'Dark Magic set — stacks Dark Magic Skill and Magic Accuracy for Drain, Aspir, and Bio.';
    elseif lower:find('enfeeb') then
        if lower:find('mnd') or lower:find('mind') then
            return 'Enfeebling Magic (MND) set — used for White Magic debuffs like Slow, Paralyze, and Silence.';
        elseif lower:find('int') then
            return 'Enfeebling Magic (INT) set — used for Black Magic debuffs like Blind, Sleep, Bind, and Gravity.';
        elseif lower:find('skill') then
            return 'Enfeebling Magic (Skill) set — stacks Enfeebling Skill for potency-scaled spells.';
        end
        return 'Enfeebling Magic set — stacks Magic Accuracy and Enfeebling Skill to land debuffs.';
    end

    -- Pet / Summoner Blood Pacts
    if lower:find('bprage') then
        return 'Blood Pact: Rage set — equipped when your Avatar uses an offensive Blood Pact.';
    elseif lower:find('bpward') then
        return 'Blood Pact: Ward set — equipped when your Avatar uses a party buff or debuff Blood Pact.';
    elseif lower:find('bpdown') then
        return 'Blood Pact Delay set — reduces cooldown timer when initiating a Blood Pact.';
    elseif lower:find('perp') then
        return 'Avatar Perpetuation set — lowers MP drain per tick while an Avatar is summoned.';
    end

    -- Defense / DT / Tanking
    if lower:find('pdt') then
        return 'Physical Damage Taken (PDT) set — reduces incoming physical melee hits.';
    elseif lower:find('mdt') then
        return 'Magic Damage Taken (MDT) set — reduces incoming magical damage and AoE spells.';
    elseif lower:find('bdt') or lower:find('breath') then
        return 'Breath Damage Taken (BDT) set — reduces dragon and monster breath attacks.';
    elseif lower:find('midcast_eva') or lower:find('eva') then
        return 'Evasion set — stacks Evasion and AGI to dodge attacks (often used while casting Utsusemi).';
    end

    -- Idle / Resting / Movement / Town / Utility
    if lower:find('rest') or lower:find('hmp') then
        return 'Resting (hMP) set — equipped while /heal resting to maximize MP recovered per tick.';
    elseif lower:find('move') or lower:find('speed') or lower:find('kite') then
        return 'Movement speed set — equipped while running to move faster or kite enemies.';
    elseif lower:find('aketon') or lower:find('town') then
        return 'Town gear set — worn while moving inside home nation cities (e.g. movement speed aketon).';
    elseif lower:find('hpdown') then
        return 'HP-Down set — lowers Max HP briefly (e.g. to trigger Sorcerer\'s Ring latent HP threshold).';
    elseif lower:find('sorcring') then
        return 'Conditional nuke overlay — equips Sorcerer\'s Ring when your HP is below its latent threshold.';
    elseif lower:find('sorcpants') then
        return 'Conditional nuke overlay — equips Sorcerer\'s Tonban on matching elemental day.';
    elseif lower:find('uggpendant') then
        return 'Conditional nuke overlay — equips Uggalepih Pendant when MP after cast is below 51%.';
    elseif lower:find('idle') or lower:find('base') then
        if lower:find('dps') then
            return 'Idle set for DPS mode — worn between fights while toggled to offensive mode.';
        elseif lower:find('mp') then
            return 'Idle set preserving Max MP — worn between fights to avoid losing MP pool.';
        end
        return 'Idle set — your default gear worn whenever you are standing out of combat.';
    end

    -- Fallback: infer from actual handler usages if name was custom
    if usages and #usages > 0 then
        local first = usages[1];
        if first.handler == 'HandleWeaponskill' then
            return 'Weapon Skill gearset equipped during Weapon Skill execution.';
        elseif first.handler == 'HandleAbility' then
            return 'Job Ability gearset equipped when activating an ability.';
        elseif first.handler == 'HandlePrecast' then
            return 'Precast gearset equipped as a spell starts casting.';
        elseif first.handler == 'HandleMidcast' then
            return 'Midcast gearset equipped as a spell finishes casting.';
        elseif first.handler == 'HandleMidshot' then
            return 'Ranged attack gearset equipped during Midshot.';
        end
    end

    return explainer.GetCategoryDescription(setObj.category);
end

function explainer.FormatUsageSummary(usages)
    if not usages or #usages == 0 then
        return nil;
    end
    local parts = {};
    for _, u in ipairs(usages) do
        if u.triggers and #u.triggers > 0 then
            -- Show up to 4 triggers cleanly so the banner stays compact
            local shown = {};
            for i = 1, math.min(4, #u.triggers) do
                table.insert(shown, u.triggers[i]);
            end
            local suffix = (#u.triggers > 4) and ', ...' or '';
            table.insert(parts, string.format('%s (%s%s)', u.friendly, table.concat(shown, ', '), suffix));
        else
            table.insert(parts, u.friendly);
        end
    end
    return table.concat(parts, '  |  ');
end

function explainer.AttachExplainers(sets, sourceLines)
    local usageMap = explainer.AnalyzeProfileRules(sourceLines);

    for _, setObj in ipairs(sets) do
        local baseKey = string.lower((setObj.displayName or setObj.name or ''):gsub('_Priority$', ''));
        local usages = usageMap[baseKey] or usageMap[string.lower(setObj.name or '')] or {};

        setObj.usages       = usages;
        setObj.explainer    = BuildSetDescriptionFromName(setObj, usages);
        setObj.usageSummary = explainer.FormatUsageSummary(usages);
    end
end

return explainer;

