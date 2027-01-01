--- @class TTT_NS
local TTT = select(2, ...);

local Main = TTT.Main;
local Util = TTT.Util;
local L = TTT.L;

local ChatEdit_InsertLink = ChatFrameUtil and ChatFrameUtil.InsertLink or ChatEdit_InsertLink
local ChatFrame_OpenChat = ChatFrameUtil and ChatFrameUtil.OpenChat or ChatFrame_OpenChat

local LEVEL_CAP = 80;

--- @class TTT_ExportInspectedBuild: NumyConfig_Module, AceHook-3.0, NumyAceEvent-3.0
local Module = Main:NewModule('ExportInspectedBuild', 'AceHook-3.0', 'NumyAceEvent-3.0');

--- @param unit UnitToken
function TTT_InspectTalents(unit)
    Module.inspecting[UnitGUID(unit)] = { unit = unit, name = UnitNameUnmodified(unit) };
    NotifyInspect(unit);
end

local TTT_InspectTalents = TTT_InspectTalents;

function Module:OnInitialize()
    --- @type table<string, { unit: string, name: string }> # [guid] = info
    self.inspecting = {};
    --- @class TTT_ExportInspectedBuild_Pool
    self.overlayPool = {
        --- @type table<BUTTON, true>
        active = {},
        --- @type BUTTON[]
        inactive = {},
        --- @param pool TTT_ExportInspectedBuild_Pool
        --- @return BUTTON?
        Acquire = function(pool)
            local btn = table.remove(pool.inactive);
            if not btn then return; end
            pool.active[btn] = true;
            return btn;
        end,
        --- @param pool TTT_ExportInspectedBuild_Pool
        --- @param btn BUTTON
        Release = function(pool, btn)
            pool.active[btn] = nil;
            table.insert(pool.inactive, btn);
            btn:ClearAllPoints();
            btn:Hide();
        end,
    };
    for i = 1, 50 do
        local btn = CreateFrame('BUTTON');
        btn:RegisterForClicks('RightButtonDown');
        btn:RegisterForClicks('RightButtonUp');
        btn:SetPassThroughButtons('LeftButton');
        btn:SetPropagateMouseMotion(true);
        btn:Hide();
        self.overlayPool.inactive[i] = btn;
    end

    Menu.ModifyMenu('MENU_CLASS_TALENT_PROFILE', function(dropdown, rootDescription, contextData)
        if self:IsEnabled() and self.db.exportOnDropdownRightClick then
            self:OnLoadoutMenuOpen(dropdown, rootDescription);
        end
    end);
    for which in pairs(UnitPopupMenus) do
        Menu.ModifyMenu('MENU_UNIT_' .. which, function(dropdown, rootDescription, contextData)
            if self:IsEnabled() and self.db.inspectTalentsMenuItem then
                self:OnUnitPopupMenu(rootDescription, contextData);
            end
        end);
    end
end

function Module:OnEnable()
    Util:OnTalentUILoad(function() self:SetupHook(); end);
    self:RegisterEvent("INSPECT_READY");
end

function Module:OnDisable()
    self:UnhookAll();
    if self.linkButton then self.linkButton:Hide(); end
    if self.exportButton then self.exportButton:Hide(); end
    self:UnregisterAllEvents();
end

function Module:GetDescription()
    return
        L['Adds a right-click option to the loadout dropdown to export your build.']
        .. '\n\n' ..
        L['Adds a button to link the currently shown build in chat.']
        .. '\n\n' ..
        L['Adds a right-click menu option to directly inspect a player\'s talents.'];
end

function Module:GetName()
    return L['Export / Inspect Loadouts'];
end

--- @param configBuilder NumyConfigBuilder
--- @param db TTT_ExportInspectedBuildDB
function Module:BuildConfig(configBuilder, db)
    self.db = db;
    --- @class TTT_ExportInspectedBuildDB
    local defaults = {
        exportOnDropdownRightClick = true,
        showLinkInChatButton = true,
        showExportButton = true,
        inspectTalentsMenuItem = true,
    };
    configBuilder:SetDefaults(defaults, true);
    local function callback()
        self:OnDisable();
        self:OnEnable();
    end
    configBuilder:MakeCheckbox(
        L['Export on Right-Click'],
        'exportOnDropdownRightClick',
        L['Adds a right-click option to the loadout dropdown to export your build.'],
        callback
    );
    configBuilder:MakeCheckbox(
        string.format(L['Show %s Button'], TALENT_FRAME_DROP_DOWN_EXPORT_CHAT_LINK or L['Post in Chat']),
        'showLinkInChatButton',
        L['Adds a button to link the currently shown build in chat.'],
        callback
    );
    if Util.is4E then
        configBuilder:MakeCheckbox(
            string.format(L['Show %s Button'], L['Export']),
            'showExportButton',
            L['Adds a button to export the currently shown build.'],
            callback
        )
    end
    configBuilder:MakeCheckbox(
        L['Inspect Talents'],
        'inspectTalentsMenuItem',
        L['Adds a right-click menu option to directly inspect a player\'s talents.'],
        callback
    );
end

--- @param rootDescription RootMenuDescriptionProxy
function Module:OnUnitPopupMenu(rootDescription, contextData)
    for i, elementDescription in rootDescription:EnumerateElementDescriptions() do
        if MenuUtil.GetElementText(elementDescription) == INSPECT then
            local button = MenuUtil.CreateButton(L['Inspect Talents'], function()
                local unit = contextData.unit;
                if not unit then return; end

                TTT_InspectTalents(unit);
            end);
            if not TalentViewerLoader then
                button:SetTooltip(function(tooltip, description)
                    GameTooltip_SetTitle(tooltip, MenuUtil.GetElementText(description));
                    GameTooltip_AddNormalLine(tooltip, L['This will permanently taint the Talent UI']);
                end);
            end
            rootDescription:Insert(button, i + 1);

            break;
        end
    end
end

--- @param unit string
--- @param guid string
--- @return string?
local function checkUnitGuid(unit, guid)
    if UnitGUID(unit) ~= guid then
        unit = UnitTokenFromGUID(guid);
        if not unit then
            return nil;
        end
    end

    return unit;
end

function Module:INSPECT_READY(_, guid)
    local info = self.inspecting[guid];
    if not info then return; end
    self.inspecting[guid] = nil;
    local unit = checkUnitGuid(info.unit, guid);
    if not unit then
        Main:Print(string.format(L['Failed to inspect %s'], info.name));
        return;
    end
    local level = UnitLevel(unit);

    local ticker;
    local startTime = GetTime();
    ticker = C_Timer.NewTicker(0, function()
        local unit = checkUnitGuid(info.unit, guid);
        if not unit or (GetTime() - startTime) > 10 then
            Main:Print(string.format(L['Failed to inspect %s'], info.name));
            ticker:Cancel();
            return;
        end
        local exportString = C_Traits.GenerateInspectImportString(unit);
        if not exportString or '' == exportString then return; end
        ticker:Cancel();

        if TalentViewerLoader then
            TalentViewerLoader:LoadTalentViewer();
        end
        local TalentViewer = TalentViewerLoader and TalentViewerLoader:GetTalentViewer();
        if TalentViewer and TalentViewer.ImportLoadout then
            TalentViewer:ImportLoadout(exportString);
            return;
        end

        local talentFrame = Util:GetTalentContainerFrame();
        if not talentFrame or not talentFrame.SetInspectString or InCombatLockdown() then return end
        talentFrame:SetInspectString(exportString, level);
        if not talentFrame:IsShown() then
            ShowUIPanel(talentFrame);
        end
    end);
end

function Module:SetupHook()
    local talentsTab = Util:GetTalentFrame();
    self:SecureHook(talentsTab, 'UpdateInspecting', 'OnUpdateInspecting');

    if self.db.showLinkInChatButton then
        if not self.linkButton then
            self.linkButton = self:MakeButton(talentsTab, true);
        end
        self.linkButton:Show();
    end
    if Util.is4E and self.db.showExportButton then
        if not self.exportButton then
            self.exportButton = self:MakeButton(talentsTab, false);
        end
        self.exportButton:Show();
    end
end

function Module:OnUpdateInspecting(talentsTab)
    local isInspecting = talentsTab:IsInspecting();
    if not isInspecting then
        self.cachedInspectSpecID = nil;
        self.cachedInspectClassID = nil;
        self.cachedInspectUnitSex = nil;
        self.cachedInspectExportString = nil;

        return;
    end
    self.cachedInspectSpecID = talentsTab:GetSpecID();
    self.cachedInspectClassID = talentsTab:GetClassID();
    self.cachedInspectUnitSex = Util:GetTalentContainerFrame():GetUnitSex();
    self.cachedInspectExportString = talentsTab:GetInspectUnit() and C_Traits.GenerateInspectImportString(talentsTab:GetInspectUnit()) or talentsTab:GetInspectString();
end

function Module:MakeButton(talentsTab, shouldLink)
    local button = CreateFrame('Button', nil, talentsTab, 'UIPanelButtonNoTooltipTemplate, UIButtonTemplate');
    local text, width, offsetX;
    if shouldLink then
        text = TALENT_FRAME_DROP_DOWN_EXPORT_CHAT_LINK or L['Post in Chat'];
        width = 100;
        offsetX = 47;
        talentsTab.TalentTreeTweaks_LinkToChatButton = button;
    else
        text = L['Export'];
        width = 80;
        offsetX = 157;
        talentsTab.TalentTreeTweaks_ExportButton = button;
    end
    button:SetText(text);
    button:SetSize(width, 22);
    button:SetPoint('BOTTOMLEFT', offsetX, 5);
    button:SetScript('OnClick', function()
        local specID = self.cachedInspectSpecID or talentsTab:GetSpecID();
        local classID = self.cachedInspectClassID or talentsTab:GetClassID();
        local unitSex = self.cachedInspectUnitSex or Util:GetTalentContainerFrame():GetUnitSex();
        local exportString = self.cachedInspectExportString or Util:GetLoadoutExportString(talentsTab);

        if not shouldLink then
            Util:CopyText(exportString, L['Talent Loadout String']);

            return;
        end

        local specName = select(2, GetSpecializationInfoByID(specID, unitSex));
        local classInfo = C_CreatureInfo.GetClassInfo(classID);
        local className = classInfo and classInfo.className;
        local classColor = RAID_CLASS_COLORS[classInfo and classInfo.classFile];
        local level = LEVEL_CAP;

        local linkDisplayText = ("[%s]"):format(TALENT_BUILD_CHAT_LINK_TEXT:format(specName, className));
        local linkText = LinkUtil.FormatLink("talentbuild", linkDisplayText, specID, level, exportString);
        local chatLink = classColor:WrapTextInColorCode(linkText);
        if not ChatEdit_InsertLink(chatLink) then
            ChatFrame_OpenChat(chatLink);
        end
    end);

    return button;
end

function Module:ApplyLoadoutMenuItemOverlay(attachment, configID)
    local btn = self.overlayPool:Acquire();
    if not btn then
        Util:DebugPrint('No buttons available in overlay pool');
        return;
    end
    btn:SetParent(attachment);
    btn:SetAllPoints();
    btn:Show();
    btn:SetScript('OnClick', function()
        local ok, configInfo = pcall(C_Traits.GetConfigInfo, configID);
        if not ok or not configInfo then return; end
        local talentsTab = Util:GetTalentFrame();
        local exportString = Util:GetLoadoutExportString(talentsTab, configID);
        Util:CopyText(exportString, L['Talent Loadout String']);
    end);
    attachment:SetScript('OnHide', function() self.overlayPool:Release(btn) end);
end

function Module:OnLoadoutMenuOpen(dropdown, rootDescription)
    for _, elementDescription in rootDescription:EnumerateElementDescriptions() do
        local configID = elementDescription:GetData();
        local ok, configInfo = pcall(C_Traits.GetConfigInfo, configID);
        if ok and configInfo then
            elementDescription:HookOnEnter(function(frame)
                if frame ~= GameTooltip:GetOwner() or not GameTooltip:IsShown() then
                    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT");
                end
                GameTooltip:AddLine(L['%s to share']:format(Util:MakeMouseClickMarkup('right')));
                GameTooltip:Show();
            end);
            elementDescription:AddInitializer(function(button, description, menu)
                -- all this crap, is only because blizzard doesn't reset the button's script when it's reused :/
                local attachment = button:AttachFrame('FRAME');
                attachment:SetAllPoints();
                attachment:SetFrameStrata(button:GetFrameStrata()); -- AttachFrame resets the strata, leaving the overlay underneath the menu
                self:ApplyLoadoutMenuItemOverlay(attachment, configID);
            end);
        end
    end
end
