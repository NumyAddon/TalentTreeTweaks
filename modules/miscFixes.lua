--- @class TTT_NS
local TTT = select(2, ...);

local Main = TTT.Main;
local Util = TTT.Util;
local L = TTT.L;

if Util.is4E then return; end

local ChatEdit_InsertLink = ChatFrameUtil and ChatFrameUtil.InsertLink or ChatEdit_InsertLink;
local GetSpellLink = C_Spell.GetSpellLink;

--- @class TTT_MiscFixes: NumyConfig_Module, AceHook-3.0
local Module = Main:NewModule('MiscFixes', 'AceHook-3.0');

function Module:OnEnable()
    EventRegistry:RegisterCallback('TalentButton.OnClick', self.OnButtonClick, self);
    Util:OnTalentUILoad(function() self:SetupHook(); end);
end

function Module:OnDisable()
    EventRegistry:UnregisterCallback('TalentButton.OnClick', self);
    EventRegistry:UnregisterCallback('Menu.OpenMenuTag', self);
    self:UnhookAll();
end

function Module:GetDescription()
    return L['Adds a few fixes for minor issues.'];
end

function Module:GetName()
    return L['Misc Fixes'];
end

--- @param configBuilder NumyConfigBuilder
--- @param db TTT_MiscFixesDB
function Module:BuildConfig(configBuilder, db)
    self.db = db;
    --- @class TTT_MiscFixesDB
    local defaults = {
        dropdownUpdateOnLoadConfigFix = true,
        dropdownFixOrder = true,
        linkChoiceNodeInChatFix = true,
        passThroughDisableOverlay = true,
    };
    configBuilder:SetDefaults(defaults, true);

-- temporarily disabled, this probably causes more issues through taint than it really solves
--     configBuilder:MakeCheckbox(
--         L['Fix issue with the loadout dropdown not updating'],
--         'dropdownUpdateOnLoadConfigFix',
--         L['Macros and certain addons that change loadouts, cause the dropdown to not update properly in some situations. This fixes that.'],
--         function(_, value)
--             if value then self:SetupDropDownUpdateHook(); else self:UnhookDropDownUpdateHook(); end
--         end
--     );
    configBuilder:MakeCheckbox(
        L['Fix the loadout dropdown having a random order'],
        'dropdownFixOrder',
        L['Changes the loadout to be ordered based on when a loadout was created.'],
        function(_, value)
            if value then self:SetupDropdownOrderHook(); else self:UnhookDropdownOrderHook(); end
        end
    );
    configBuilder:MakeCheckbox(
        L['Fix issue that prevents linking choice talents in chat, when inspecting a build'],
        'linkChoiceNodeInChatFix'
    );
    configBuilder:MakeCheckbox(
        L['Stops the overlay from blocking clicks / hover when changing loadouts'],
        'passThroughDisableOverlay',
        nil,
        function()
            self:HandleOverlay()
        end
    );
end

function Module:SetupHook()
    if self.db.dropdownUpdateOnLoadConfigFix then
        -- temporarily disabled, this probably causes more issues through taint than it really solves
        -- self:SetupDropDownUpdateHook();
    end
    if self.db.dropdownFixOrder then
        self:SetupDropdownOrderHook();
    end
    self:HandleOverlay();
end

function Module:OnButtonClick(buttonFrame, mouseButton)
    if not self.db.linkChoiceNodeInChatFix then
        return;
    end

    -- The default UI has an early return if IsInspecting is true, which prevents linking to chat
    if
        mouseButton == 'LeftButton' and buttonFrame and buttonFrame.selectionIndex
        and buttonFrame.IsInspecting and buttonFrame:IsInspecting() and IsModifiedClick("CHATLINK")
    then
        local spellID = buttonFrame:GetSpellID();
        if spellID then
            local spellLink = GetSpellLink(spellID);
            ChatEdit_InsertLink(spellLink);
        end
    end
end

function Module:SetupDropdownOrderHook()
    if not self:IsEnabled() then return; end

    EventRegistry:RegisterCallback('Menu.OpenMenuTag', self.OnMenuOpened, self);
end

function Module:UnhookDropdownOrderHook()
    EventRegistry:UnregisterCallback('Menu.OpenMenuTag', self);
end

--- @param tag string
function Module:OnMenuOpened(tag)
    if tag ~= 'MENU_CLASS_TALENT_PROFILE' then return; end

    local menuFrame = Menu.GetManager():GetOpenMenu();
    if not menuFrame then return; end

    self:ReorderLoadoutMenu(menuFrame);
end

--- @param menuFrame Frame
function Module:ReorderLoadoutMenu(menuFrame)
    local chain = self:GetMenuLayoutChain(menuFrame);
    if not chain then return; end

    --- @type TTT_MiscFixes_LoadoutRadio[]
    local radios = {};
    --- @type TTT_MiscFixes_MenuElementFrame[]
    local original = {};
    --- @type number[]
    local loadoutIndexes = {};
    for index, link in ipairs(chain) do
        if link.frame:IsProtected() and InCombatLockdown() then return; end

        original[index] = link.frame;
        local description = link.frame:GetElementDescription();
        local configID = description:IsRadio() and description:GetData();
        if type(configID) == 'number' then
            radios[#radios + 1] = { configID = configID, slot = index, frame = link.frame };
            loadoutIndexes[#loadoutIndexes + 1] = index;
        end
    end

    table.sort(
    radios,
        --- @param a TTT_MiscFixes_LoadoutRadio
        --- @param b TTT_MiscFixes_LoadoutRadio
        function (a, b)
            -- negative IDs (the Starter Build) go last, positive IDs ascending
            local aNegative, bNegative = a.configID < 0, b.configID < 0;
            if aNegative ~= bNegative then return bNegative; end
            if aNegative or (a.configID == b.configID) then return a.slot < b.slot; end

            return a.configID < b.configID;
        end
    );
    local frames = CopyTable(original, true);
    local changed = false;
    for i, radio in ipairs(radios) do
        frames[loadoutIndexes[i]] = radio.frame;
        changed = changed or (radio.slot ~= loadoutIndexes[i]);
    end
    if not changed then return; end

    local ok = pcall(self.ApplyMenuOrder, self, chain, frames);
    if not ok then
        self:ApplyMenuOrder(chain, original); -- a failed re-anchor leaves rows without anchors
    end
end

--- @param menuFrame Frame
--- @return TTT_MiscFixes_MenuLink[]? chain # element frames in layout order, nil when the menu isn't a simple vertical list
function Module:GetMenuLayoutChain(menuFrame)
    --- @type table<ScriptRegion, TTT_MiscFixes_MenuLink> # [relativeTo] = the element anchored below it
    local byRelativeTo = {};
    local count = 0;
    --- @type TTT_MiscFixes_MenuElementFrame[]
    local children = { menuFrame:GetChildren() };
    for _, child in ipairs(children) do
        if child.GetElementDescription and child:IsShown() then
            if child:GetNumPoints() ~= 1 then return nil; end

            local point, relativeTo, relativePoint, x, y = child:GetPoint(1);
            if (not relativeTo) or byRelativeTo[relativeTo] then return nil; end

            byRelativeTo[relativeTo] = {
                frame = child,
                point = point,
                relativeTo = relativeTo,
                relativePoint = relativePoint,
                x = x,
                y = y,
            };
            count = count + 1;
        end
    end

    --- @type TTT_MiscFixes_MenuLink[]
    local chain = {};
    local link = byRelativeTo[menuFrame];
    while link do
        chain[#chain + 1] = link;
        link = byRelativeTo[link.frame];
    end
    if (count == 0) or (#chain ~= count) then return nil; end

    return chain;
end

--- @param chain TTT_MiscFixes_MenuLink[]
--- @param frames TTT_MiscFixes_MenuElementFrame[] # the frame to put in each slot of the chain
function Module:ApplyMenuOrder(chain, frames)
    for _, frame in ipairs(frames) do
        frame:ClearAllPoints();
    end
    for slot, frame in ipairs(frames) do
        local link = chain[slot];
        local relativeTo = ((slot == 1) and link.relativeTo) or frames[slot - 1];
        frame:SetPoint(link.point, relativeTo, link.relativePoint, link.x, link.y);
    end
end

function Module:SetupDropDownUpdateHook()
    local talentsTab = Util:GetTalentFrame();
    local dropdown = talentsTab.LoadSystem;

    self:SecureHook(talentsTab, 'CheckUpdateLastSelectedConfigID', function(frame, configID)
        if
            frame:IsInspecting() or not configID or configID == C_ClassTalents.GetActiveConfigID()
        then
            return;
        end

        dropdown:SetSelectionID(configID);
    end)
end

function Module:UnhookDropDownUpdateHook()
    self:Unhook(Util:GetTalentFrame(), 'CheckUpdateLastSelectedConfigID');
end

function Module:HandleOverlay()
    local talentsTab = Util:GetTalentFrameIfLoaded();
    if not talentsTab then return; end
    local overlay = talentsTab.DisabledOverlay;
    if not overlay then return; end

    if self.db.passThroughDisableOverlay then
        overlay:EnableMouse(false);
    else
        overlay:EnableMouse(true);
    end
end
