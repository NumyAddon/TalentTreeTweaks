--- @class TTT_NS
local TTT = select(2, ...);

local Main = TTT.Main;
local Util = TTT.Util;
local L = TTT.L;

if Util.is4E then return; end

-- the bars MultiActionBar_ShowAllGrids and MultiActionBar_HideAllGrids go over
local ACTION_BAR_NAMES = { 'MultiBarBottomLeft', 'MultiBarBottomRight', 'MultiBarRight', 'MultiBarLeft', 'MultiBar5', 'MultiBar6', 'MultiBar7' };

--- @class TTT_ReduceTaintModule: NumyConfig_Module, AceHook-3.0
local Module = Main:NewModule('ReduceTaint', 'AceHook-3.0');

function Module:OnInitialize()
    Menu.ModifyMenu('MENU_CLASS_TALENT_PROFILE', function(dropdown, rootDescription, contextData)
        if not self:IsEnabled() then return; end
        self:OnLoadoutMenuOpen(dropdown, rootDescription);
    end);
end

function Module:OnEnable()
    Util:OnTalentUILoad(function() self:SetupHook(); end, 1); -- load before any other module
end

function Module:OnDisable()
    self:UnhookAll();
end

function Module:GetDescription()
    return
        L['Implements various workarounds around taint.']
        .. '\n\n' ..
        L['A workaround for one of the ways that Talent Tree taint can block action buttons from working.']
        .. '\n\n' ..
        L['Replace the Share Loadout button, to open a copy/paste popup instead of automatically copying to clipboard when needed.'];
end

function Module:GetName()
    return L['Reduce Taint'];
end

--- @param configBuilder NumyConfigBuilder
--- @param db TTT_ReduceTaintModuleDB
function Module:BuildConfig(configBuilder, db)
    self.db = db;
    --- @class TTT_ReduceTaintModuleDB
    local defaults = {
        alwaysReplaceShareButton = false,
        disableCastbar = true,
    };
    configBuilder:SetDefaults(defaults, true);

    configBuilder:MakeText(L['You have to reload your UI after disabling this module, for some of the change to take effect.']);
    configBuilder:MakeCheckbox(
        L['Always Replace Share Button'],
        'alwaysReplaceShareButton',
        L['Replace the Share Loadout button, to open a copy/paste popup instead of automatically copying to clipboard when possible.']
    );
    configBuilder:MakeCheckbox(
        L['Disable Custom Castbar'],
        'disableCastbar',
        L['Midnight introduced some changes that cause the custom castbar to throw errors when switching talents.'],
        function()
            local talentsTab = Util:GetTalentFrameIfLoaded()
            if talentsTab then
                self:HandleCastbarTaint(talentsTab);
            end
        end
    );
end

function Module:SetupHook()
    local talentsTab = Util:GetTalentFrame();
    local talentContainerFrame = Util:GetTalentContainerFrame();

    self:SecureHook(talentsTab, 'UpdateInspecting', 'OnUpdateInspecting');
    self:ReplaceCopyLoadoutButton(talentsTab);

    self:SecureHookScript(talentContainerFrame, 'OnShow', 'CleanActionBars');
    -- called from the OnHide, before it clears the inspect unit and hides the action bar grids
    self:SecureHook(FrameUtil, 'UnregisterFrameForEvents', function(frame)
        if frame == talentContainerFrame then
            self:CleanActionBars();
            self:MakeOnHideSafe();
        end
    end);
    self:SecureHookScript(talentContainerFrame, 'OnHide', function()
        RunNextFrame(function() self:FinishHide(); end); -- OnHide and the panel manager have to finish first
    end);
    self:HandleCastbarTaint(talentsTab);
end

function Module:OnUpdateInspecting(talentsTab)
    local isInspecting = talentsTab:IsInspecting();
    if not isInspecting then
        self.cachedInspectExportString = nil;

        return;
    end
    self.cachedInspectExportString = talentsTab:GetInspectUnit() and C_Traits.GenerateInspectImportString(talentsTab:GetInspectUnit()) or talentsTab:GetInspectString();
end

function Module:ReplaceCopyLoadoutButton(talentsTab)
    talentsTab.InspectCopyButton:SetOnClickHandler(function()
        local loadoutString =
            self.cachedInspectExportString
            or (talentsTab:GetInspectUnit() and C_Traits.GenerateInspectImportString(talentsTab:GetInspectUnit()) or talentsTab:GetInspectString());
        if loadoutString and (loadoutString ~= '') then
            Util:CopyText(loadoutString, L['Inspected Build']);
        end
    end);
end

local function setTrue(table, key)
    TextureLoadingGroupMixin.AddTexture({ textures = table }, key);
end
local function setNil(table, key)
    TextureLoadingGroupMixin.RemoveTexture({ textures = table }, key);
end

--- @param talentsTab PlayerSpellsFrame_TalentsFrame
function Module:HandleCastbarTaint(talentsTab)
    if self.db.disableCastbar then
        setNil(talentsTab, 'enableCommitCastBar');
    else
        setTrue(talentsTab, 'enableCommitCastBar');
    end
end

function Module:CleanActionBars()
    for _, barName in ipairs(ACTION_BAR_NAMES) do
        local bar = _G[barName];
        if not issecurevariable(bar, 'showAllButtons') then
            setNil(bar, 'showAllButtons');
            -- the tainted SetShowGrid refilled this list too; the bar refills it on its next UpdateShownButtons
            for i = #bar.shownButtonContainers, 1, -1 do
                setNil(bar.shownButtonContainers, i);
            end
        end
    end
end

function Module:MakeOnHideSafe()
    local talentContainerFrame = Util:GetTalentContainerFrame();
    if not issecurevariable(talentContainerFrame, 'lockInspect') then
        if not talentContainerFrame.lockInspect then
            setNil(talentContainerFrame, 'lockInspect');
        else
            setTrue(talentContainerFrame, 'lockInspect');
        end
    end
    -- OnHide resets a secure inspect by itself; clearing it here would force the tainted reset below
    if issecurevariable(talentContainerFrame, 'inspectUnit') and issecurevariable(talentContainerFrame, 'inspectString') then return; end

    local isInspecting = talentContainerFrame:IsInspecting();
    setNil(talentContainerFrame, 'inspectUnit');
    setNil(talentContainerFrame, 'inspectString');
    self.inspectResetPending = isInspecting;
end

function Module:FinishHide()
    if self.inspectResetPending then
        self.inspectResetPending = false;
        self:ResetInspectLayout();
    end
    self:CleanContainerFields();
end

function Module:ResetInspectLayout()
    local talentContainerFrame = Util:GetTalentContainerFrame();
    -- Addons like NoAutoClose take the frame out of UIPanelWindows, which allows the reset in combat
    if InCombatLockdown() and UIPanelWindows[talentContainerFrame:GetName()] then
        if not self.inspectResetQueued then
            self.inspectResetQueued = true;
            Util:AddToCombatLockdownQueue(function()
                self.inspectResetQueued = false;
                self:ResetInspectLayout();
                self:CleanContainerFields(); -- the reset just tainted isMinimizingEnabled again
            end);
        end

        return;
    end
    -- a later inspect either owns the layout now, or has already reset it
    if not talentContainerFrame:IsInspecting() and not Util:GetTalentFrame().ApplyButton:IsShown() then
        talentContainerFrame:SetInspecting(nil, nil, nil);
        -- SetInspecting just wrote tainted nils to both fields
        setNil(talentContainerFrame, 'inspectUnit');
        setNil(talentContainerFrame, 'inspectString');
    end
end

function Module:CleanContainerFields()
    local talentContainerFrame = Util:GetTalentContainerFrame();
    if talentContainerFrame:IsInspecting() then return; end

    if not issecurevariable(talentContainerFrame, 'isMinimizingEnabled') then
        setTrue(talentContainerFrame, 'isMinimizingEnabled'); -- SetInspecting sets it to "not inspecting"
    end
    if not talentContainerFrame:IsShown() and not issecurevariable(talentContainerFrame.internalTabTracker, 'tabID') then
        -- nil is what a freshly loaded frame has: UpdateTabs picks the default tab on the next show
        setNil(talentContainerFrame.internalTabTracker, 'tabID');
    end
end

local function replacedShareButtonCallback()
    local exportString = Util:GetTalentFrame():GetLoadoutExportString();
    Util:CopyText(exportString, L['Talent Loadout String']);
end

--- @param rootDescription RootMenuDescriptionProxy
function Module:OnLoadoutMenuOpen(dropdown, rootDescription)
    for _, elementDescription in rootDescription:EnumerateElementDescriptions() do
        if elementDescription.text == TALENT_FRAME_DROP_DOWN_EXPORT then
            if not self:ShouldReplaceShareButton(elementDescription) then return; end

            for _, subElementDescription in elementDescription:EnumerateElementDescriptions() do
                if subElementDescription.text == TALENT_FRAME_DROP_DOWN_EXPORT_CLIPBOARD then
                    subElementDescription:SetResponder(replacedShareButtonCallback);
                end
            end
        end
    end
end

--- @param elementDescription ElementMenuDescriptionProxy
function Module:ShouldReplaceShareButton(elementDescription)
    return
        self.db.alwaysReplaceShareButton
        or not issecurevariable(elementDescription, 'text')
        or not issecurevariable(Util:GetTalentFrame(), 'configID');
end
