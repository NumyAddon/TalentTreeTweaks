--- @class TTT_NS
local TTT = select(2, ...);

local Main = TTT.Main;
local Util = TTT.Util;
local L = TTT.L;

local ChatFrame_AddMessageEventFilter = ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter or ChatFrame_AddMessageEventFilter
local ChatFrame_RemoveMessageEventFilter = ChatFrameUtil and ChatFrameUtil.RemoveMessageEventFilter or ChatFrame_RemoveMessageEventFilter

local LINK_TYPE = 'talentbuild';
local LEVELING_LINK_PATTERN = '(|Htalentbuild:%d+:%d+:[^|]+%-LVL%-[^|]+|h%[)';
local LEVELING_ICON = CreateAtlasMarkup('GarrMission_CurrencyIcon-Xp', 16, 16);

--- @class TTT_ClickableExportStringsInChat: NumyConfig_Module, AceHook-3.0, NumyAceEvent-3.0
local Module = Main:NewModule('ClickableExportStringsInChat', 'AceHook-3.0', 'NumyAceEvent-3.0');
Module.bitWidthHeaderVersion = 8;
Module.bitWidthSpecID = 16;
Module.bitWidthRanksPurchased = 6;
local LEVELING_EXPORT_STRING_PATERN = ".+%-LVL%-.+";

local LTT = Util.LibTalentTree;

local events = {
    CHAT_MSG_BATTLEGROUND = true,
    CHAT_MSG_BATTLEGROUND_LEADER = true,
    CHAT_MSG_BN_WHISPER = true,
    CHAT_MSG_BN_WHISPER_INFORM = true,
    CHAT_MSG_CHANNEL = true,
    CHAT_MSG_EMOTE = true,
    CHAT_MSG_GUILD = true,
    CHAT_MSG_INSTANCE_CHAT = true,
    CHAT_MSG_INSTANCE_CHAT_LEADER = true,
    CHAT_MSG_OFFICER = true,
    CHAT_MSG_PARTY = true,
    CHAT_MSG_PARTY_LEADER = true,
    CHAT_MSG_RAID = true,
    CHAT_MSG_RAID_LEADER = true,
    CHAT_MSG_RAID_WARNING = true,
    CHAT_MSG_SAY = true,
    CHAT_MSG_WHISPER = true,
    CHAT_MSG_WHISPER_INFORM = true,
    CHAT_MSG_YELL = true,
};

local function Filter(_, _, message, ...)
    local newMessage = Module:ReplaceChatMessage(message);
    if newMessage == message then return false; end

    return false, newMessage, ...;
end

local LOADOUT_SERIALIZATION_VERSION;
local SUPPORTED_SERIALIZATION_VERSIONS = { [1] = false, [2] = true };
function Module:OnInitialize()
    self.debug = false;
    LOADOUT_SERIALIZATION_VERSION = C_Traits.GetLoadoutSerializationVersion and C_Traits.GetLoadoutSerializationVersion() or 2;

    --- @type { level: number, exportString: string }? # the talentbuild link under the cursor
    self.hoveredLoadout = nil;
    --- @type { level: number, exportString: string }? # the link that was under the cursor when the import overlay was pressed
    self.importLoadout = nil;
    self.importDialogShown = false;
    self.reopenOnRelease = false;
    self.importSwappedIn = false;

    self:CreateOverlays();
end

function Module:OnEnable()
    for event in pairs(events) do
        ChatFrame_AddMessageEventFilter(event, Filter)
    end
    EventRegistry:RegisterCallback('ChatFrame.OnHyperlinkEnter', self.OnHyperlinkEnter, self);
    EventRegistry:RegisterCallback('ChatFrame.OnHyperlinkLeave', self.OnHyperlinkLeave, self);
    local chattyHandler = Chattynator and Chattynator.API and Chattynator.API.GetHyperlinkHandler and Chattynator.API.GetHyperlinkHandler();
    if chattyHandler then
        self:SecureHookScript(chattyHandler, 'OnHyperlinkEnter');
        self:SecureHookScript(chattyHandler, 'OnHyperlinkLeave');
    end
end

function Module:OnDisable()
    for event in pairs(events) do
        ChatFrame_RemoveMessageEventFilter(event, Filter);
    end
    self:UnhookAll();
    EventRegistry:UnregisterCallback('ChatFrame.OnHyperlinkEnter', self);
    EventRegistry:UnregisterCallback('ChatFrame.OnHyperlinkLeave', self);
    self:OnHyperlinkLeave();
    if self.importSwappedIn then
        self:SwapOutImportDialog();
    end
end

function Module:GetDescription()
    return L['Talent Loadout links are improved, to allow you to use modifiers, to copy the link, import it as a loadout, open it in Talent Tree Viewer (if installed) etc.\nOptionally, it can also scan your chat for any loadout string that was sent as normal regular text.'];
end

function Module:GetName()
    return L['Improved Loadout Links'];
end

--- @param configBuilder NumyConfigBuilder
--- @param db TTT_ClickableExportStringsInChatDB
function Module:BuildConfig(configBuilder, db)
    self.db = db;
    --- @class TTT_ClickableExportStringsInChatDB
    local defaults = {
        disableDetectionFromStrings = true,
    };
    configBuilder:SetDefaults(defaults, true);

    configBuilder:MakeCheckbox(
        L['Disable detection for loadout strings in chat'],
        'disableDetectionFromStrings',
        L['Disables the module from scanning your chat for any loadout string that was sent as normal regular text. This can potentially reduce performance issues, especially on bussier realms.']
    );

    configBuilder:MakeButton(
        L['Show Example link in chat'],
        function()
            local talentTab = Util:GetTalentFrame();
            local exportString = Util:GetLoadoutExportString(talentTab);
            print(L['Example of a regular string'], self:ReplaceChatMessage(exportString), self.db.disableDetectionFromStrings and '' or L['(was %s)']:format(exportString));

            local linkDisplayText = ('[%s]'):format(TALENT_BUILD_CHAT_LINK_TEXT:format(PlayerUtil.GetSpecName(), PlayerUtil.GetClassName()));
            local linkText = LinkUtil.FormatLink(LINK_TYPE, linkDisplayText, PlayerUtil.GetCurrentSpecID(), UnitLevel('player'), exportString);
            local chatLink = PlayerUtil.GetClassColor():WrapTextInColorCode(linkText);
            print(L['Example of a loadout link'], self:ReplaceChatMessage(chatLink));
        end,
        L['Shows an example of a clickable link in chat.']
    );
end

function Module:DebugPrint(...)
    if self.debug then
        print(...)
    end
end

function Module:CreateOverlays()
    self.EatAllOverlay = self:CreateOverlay();
    self.EatAllOverlay:SetScript('OnClick', function(_, button) self:OnOverlayClick(button); end);

    self.EatRightOverlay = self:CreateOverlay();
    self.EatRightOverlay:SetScript('OnClick', function(_, button) self:OnOverlayClick(button); end);
    self.EatRightOverlay:SetPassThroughButtons('LeftButton');

    self.ImportOverlay = self:CreateOverlay('InsecureActionButtonTemplate');
    self.ImportOverlay:RegisterForClicks('AnyUp', 'AnyDown');
    self.ImportOverlay:SetAttribute('clickbutton', TalentMicroButton);
    self.ImportOverlay:SetScript('PreClick', function(_, button, down) self:OnImportPreClick(button, down); end);
    self.ImportOverlay:SetScript('PostClick', function(_, button, down) self:OnImportPostClick(button, down); end);

    self:UpdateOverlay();
end

--- @param template string?
--- @return Button
function Module:CreateOverlay(template)
    local overlay = CreateFrame('Button', nil, UIParent, template);
    overlay:Hide();
    overlay:SetFrameStrata('TOOLTIP');
    overlay:SetAllPoints(UIParent);
    overlay:RegisterForClicks('AnyUp');
    overlay:SetPropagateMouseMotion(true);

    return overlay;
end

function Module:WrapTooltipTextInColor(clickText, action)
    return ('|cffeda55f%s|r %s'):format(clickText, (action));
end

--- @param chatFrame Frame
--- @param link string
function Module:OnHyperlinkEnter(chatFrame, link)
    if issecretvalue(link) then return; end

    local linkType, specID, level, exportString = string.split(':', link);
    if linkType ~= LINK_TYPE then
        return;
    end
    specID = tonumber(specID);
    level = tonumber(level);
    local classID = Util.specToClassMap[specID];
    if not (level and exportString and classID) then return; end

    local hasLevelingBuild = not not exportString:match(LEVELING_EXPORT_STRING_PATERN);
    local talentViewerEnabled = Main:IsTalentTreeViewerEnabled();
    local className, classFileName = GetClassInfo(classID);
    local classColor = RAID_CLASS_COLORS[classFileName];
    local specName = select(2, GetSpecializationInfoByID(specID));
    local prettyLinkText = classColor:WrapTextInColorCode(('%s %s (lvl %d)'):format(specName, className, level));

    local click = Util:MakeMouseClickMarkup('left');
    local altClick = ALT_KEY_TEXT .. ' + ' .. click;
    local ctrlClick = CTRL_KEY_TEXT .. ' + ' .. click;
    local shiftLeftClick = SHIFT_KEY_TEXT .. ' + ' .. click;
    local shiftRightClick = SHIFT_KEY_TEXT .. ' + ' .. Util:MakeMouseClickMarkup('right');

    local actionCopyLoadout = L['Copy Loadout'];
    local actionImportLoadout = L['Import Loadout'];

    self.showingTooltip = true;
    GameTooltip:SetOwner(chatFrame, 'ANCHOR_CURSOR');
    GameTooltip:AddLine(HIGHLIGHT_FONT_COLOR:WrapTextInColorCode(('Talent Tree Tweaks - %s'):format(prettyLinkText)));
    if hasLevelingBuild then
        GameTooltip:AddLine(LEVELING_ICON .. L['This loadout includes leveling information.']);
    end
    if talentViewerEnabled then
        GameTooltip:AddLine(self:WrapTooltipTextInColor(click, L['Open in Talent Tree Viewer']))
        GameTooltip:AddLine(self:WrapTooltipTextInColor(altClick, L['Open loadout in default Inspect UI']))
        GameTooltip:AddLine(self:WrapTooltipTextInColor(ctrlClick, actionImportLoadout))
    else
        GameTooltip:AddLine(self:WrapTooltipTextInColor(click, L['Open loadout in default Inspect UI']))
        GameTooltip:AddLine(self:WrapTooltipTextInColor(ctrlClick, actionImportLoadout))
    end
    GameTooltip:AddLine(self:WrapTooltipTextInColor(shiftLeftClick, L['Link in chat']))
    GameTooltip:AddLine(self:WrapTooltipTextInColor(shiftRightClick, actionCopyLoadout))
    GameTooltip:Show();

    self.hoveredLoadout = { level = level, exportString = exportString };
    self:RegisterEvent('MODIFIER_STATE_CHANGED', 'UpdateOverlay');
    self:UpdateOverlay();
end

function Module:OnHyperlinkLeave()
    if self.showingTooltip then
        self.showingTooltip = false;
        GameTooltip:Hide();
    end
    if not self.hoveredLoadout then return; end

    self.hoveredLoadout = nil;
    self:UnregisterEvent('MODIFIER_STATE_CHANGED');
    self:UpdateOverlay();
end

--- @return Button? # the overlay that has to take the next click on the hovered link, nil when the click is Blizzard's to handle
function Module:GetRelevantOverlay()
    if not self.hoveredLoadout then return nil; end
    if IsShiftKeyDown() then
        -- with no edit box to insert the link into, Blizzard's handler would open the inspect instead
        return (GetCurrentKeyBoardFocus() and self.EatRightOverlay) or self.EatAllOverlay;
    end
    if IsControlKeyDown() then return self.ImportOverlay; end
    if IsAltKeyDown() or not Main:IsTalentTreeViewerEnabled() then return nil; end

    return self.EatAllOverlay;
end

function Module:UpdateOverlay()
    local overlayToShow = self:GetRelevantOverlay();
    self.EatAllOverlay:SetShown(overlayToShow == self.EatAllOverlay);
    self.EatRightOverlay:SetShown(overlayToShow == self.EatRightOverlay);
    self.ImportOverlay:SetShown(overlayToShow == self.ImportOverlay);
end

--- @param button mouseButton
function Module:OnOverlayClick(button)
    local loadout = self.hoveredLoadout;
    if not loadout then return; end

    if not IsShiftKeyDown() then
        self:OpenInTalentTreeViewer(loadout.level, loadout.exportString);
    elseif button ~= 'LeftButton' then
        Util:CopyText(loadout.exportString, L['Talent Loadout String']);
    end
end

--- @return boolean shown
--- @return boolean inspecting # the tab shows a linked or inspected build, not the player's own talents
function Module:GetTalentTabState()
    local talentFrame = Util:GetTalentContainerFrameIfLoaded();
    if
        not talentFrame
        or not talentFrame:IsShown()
        or not talentFrame:IsFrameTabActive(PlayerSpellsUtil.FrameTabs.ClassTalents)
    then
        return false, false;
    end

    return true, talentFrame:IsInspecting();
end

--- @param button mouseButton
--- @param down boolean
function Module:OnImportPreClick(button, down)
    local isLeftClick = button == 'LeftButton';
    local talentTabShown, isInspecting = self:GetTalentTabState();
    self.importLoadout = self.hoveredLoadout or self.importLoadout;
    if down then
        self.importDialogShown = false;
        -- the import fails while a build is inspected: close the frame on press, which ends the inspect, and reopen it on release
        self.reopenOnRelease = isLeftClick and isInspecting and not InCombatLockdown();
    end

    local useOnKeyDown = nil;
    if self.reopenOnRelease then
        useOnKeyDown = down;
    end
    self.ImportOverlay:SetAttribute('useOnKeyDown', useOnKeyDown);

    local shouldClick = isLeftClick and (self.reopenOnRelease or not talentTabShown);
    self.ImportOverlay:SetAttribute('type', (shouldClick and 'click') or nil);
end

--- @param button mouseButton
--- @param down boolean
function Module:OnImportPostClick(button, down)
    local loadout = self.importLoadout;
    if (button ~= 'LeftButton') or self.importDialogShown or not loadout then return; end

    local talentTabShown, isInspecting = self:GetTalentTabState();
    if talentTabShown and not isInspecting then
        self.importDialogShown = true;
        self:ShowImportDialog(loadout.exportString);

        return;
    end
    if down then return; end

    if InCombatLockdown() then
        UIErrorsFrame:AddMessage(ERR_NOT_IN_COMBAT, RED_FONT_COLOR:GetRGB());
    else
        Main:Print(L['Could not open the Talents tab to import the loadout.']);
    end
end

function Module:OpenInTalentTreeViewer(level, exportString)
    if TalentViewerLoader then
        TalentViewerLoader:LoadTalentViewer();
    else
        C_AddOns.LoadAddOn('TalentTreeViewer');
    end
    if not TalentViewer or not TalentViewer.ImportLoadout then
        self:OpenInDefaultUI(level, exportString);
        print(L['Error opening in TalentTreeViewer. Showing default Blizzard inspect UI instead.']);

        return;
    end
    TalentViewer:ImportLoadout(exportString);
end

--- @param exportString string
function Module:ShowImportDialog(exportString)
    local dialog = ClassTalentLoadoutImportDialog;
    local importEditBox = dialog.ImportControl:GetEditBox();
    if self.importSwappedIn then
        importEditBox:SetText(exportString);

        return;
    end
    if dialog:IsShown() then
        StaticPopupSpecial_Hide(dialog); -- ShowDialog would otherwise hide it first, so let's just manually hide it here
    end
    self:SwapInImportDialog();

    local nameEditBox = dialog.NameControl:GetEditBox();
    nameEditBox:SetAutoFocus(true);
    importEditBox:SetAutoFocus(false);
    dialog:ShowDialog();
    importEditBox:SetText(exportString);
    nameEditBox:SetAutoFocus(false);
    importEditBox:SetAutoFocus(true);
end

--- @return Frame
function Module:GetImportDialogProxy()
    if self.ImportDialogProxy then return self.ImportDialogProxy; end

    local dialog = ClassTalentLoadoutImportDialog;
    local proxy = CreateFrame('Frame', nil, dialog);
    proxy:SetAllPoints(dialog);
    proxy:SetUsingParentLevel(true); -- like the dialog's Border, so the controls keep their frame level
    proxy.OnAccept = function() self:OnImportAccept(); end;
    proxy.OnCancel = function() dialog:OnCancel(); end;
    proxy.OnTextChanged = function() self:OnImportTextChanged(); end;
    proxy:SetScript('OnHide', function() self:SwapOutImportDialog(); end);
    self.ImportDialogProxy = proxy;

    self.ImportAcceptButton = CreateFrame('Button', nil, proxy, 'ClassTalentLoadoutDialogButtonTemplate');
    self.ImportAcceptButton:Hide();
    self.ImportAcceptButton:SetPoint('BOTTOMRIGHT', dialog.ContentArea, 'BOTTOM', -5, 0); -- where the dialog's own AcceptButton sits
    self.ImportAcceptButton:SetText(HUD_CLASS_TALENTS_IMPORT_LOADOUT_ACCEPT_BUTTON);
    self.ImportAcceptButton:SetDisabledTooltip(HUD_CLASS_TALENTS_IMPORT_ERROR_IMPORT_STRING_AND_NAME);
    self.ImportAcceptButton:SetOnClickHandler(function() self:OnImportAccept(); end);

    return proxy;
end

function Module:SwapInImportDialog()
    local dialog = ClassTalentLoadoutImportDialog;
    local proxy = self:GetImportDialogProxy();
    dialog.ImportControl:SetParent(proxy);
    dialog.NameControl:SetParent(proxy);
    self.importSwappedIn = true;

    local checkbox = self:GetImportIntoCurrentCheckbox();
    if checkbox and not self.importCheckboxHooked then
        self.importCheckboxHooked = true;
        checkbox:HookScript('OnClick', function()
            if self.importSwappedIn then self:UpdateImportAcceptButton(); end
        end);
    end
    self:UpdateImportAcceptButton();
end

function Module:SwapOutImportDialog()
    if not self.importSwappedIn then return; end

    local dialog = ClassTalentLoadoutImportDialog;
    dialog.ImportControl:SetParent(dialog);
    dialog.NameControl:SetParent(dialog);
    self.importSwappedIn = false;
    self.ImportAcceptButton:Hide();
    dialog.AcceptButton:SetShown(not self:IsImportIntoCurrentChecked());
end

--- @return CheckButton?
function Module:GetImportIntoCurrentCheckbox()
    --- @type TTT_ImportIntoCurrentLoadout
    local importModule = Main:GetModule('ImportIntoCurrentLoadout');

    return importModule.checkbox;
end

--- @return boolean
function Module:IsImportIntoCurrentChecked()
    local checkbox = self:GetImportIntoCurrentCheckbox();

    return (checkbox and checkbox:IsShown() and checkbox:GetChecked()) or false;
end

function Module:UpdateImportAcceptButton()
    local dialog = ClassTalentLoadoutImportDialog;
    dialog.AcceptButton:Hide();
    self.ImportAcceptButton:SetShown(not self:IsImportIntoCurrentChecked());
    self.ImportAcceptButton:SetEnabled(dialog.AcceptButton:IsEnabled());
end

function Module:OnImportTextChanged()
    ClassTalentLoadoutImportDialog:OnTextChanged();
    self:UpdateImportAcceptButton();
end

function Module:OnImportAccept()
    local dialog = ClassTalentLoadoutImportDialog;
    if not dialog.AcceptButton:IsEnabled() then return; end

    local success, errorText = self:ImportAsNewLoadout(dialog.ImportControl:GetText(), dialog.NameControl:GetText());
    if success then
        StaticPopupSpecial_Hide(dialog);
    else
        ClassTalentImportExportMixin:ShowImportError(errorText);
    end
end

local function SetTrue(tbl, key)
    TextureLoadingGroupMixin.AddTexture({ textures = tbl }, key);
end

--- manually import, since going through the talent UI taints -.-
--- @param importText string
--- @param loadoutName string
--- @return boolean success
--- @return string? errorText
function Module:ImportAsNewLoadout(importText, loadoutName)
    local talentsTab = Util:GetTalentFrame();
    -- if the talent UI isn't showing, the dropdown won't be correct
    if talentsTab:IsInspecting() or not talentsTab:IsVisible() then return false, LOADOUT_ERROR_IMPORT_FAILED; end

    local ImportExportMixin = ClassTalentImportExportMixin;
    local importStream = ExportUtil.MakeImportDataStream(importText);
    local headerValid, serializationVersion, specID, treeHash = ImportExportMixin:ReadLoadoutHeader(importStream);
    if not headerValid then return false, LOADOUT_ERROR_BAD_STRING; end
    if serializationVersion ~= LOADOUT_SERIALIZATION_VERSION then return false, LOADOUT_ERROR_SERIALIZATION_VERSION_MISMATCH; end
    if specID ~= PlayerUtil.GetCurrentSpecID() then return false, LOADOUT_ERROR_WRONG_SPEC; end

    local configID = C_ClassTalents.GetActiveConfigID();
    local treeID = C_ClassTalents.GetTraitTreeForSpec(specID);
    if not configID or not treeID then return false, LOADOUT_ERROR_IMPORT_FAILED; end
    if not ImportExportMixin:IsHashEmpty(treeHash) and not ImportExportMixin:HashEquals(treeHash, C_Traits.GetTreeHash(treeID)) then
        return false, LOADOUT_ERROR_TREE_CHANGED;
    end

    local loadoutContent = ImportExportMixin:ReadLoadoutContent(importStream, treeID);
    local entries = ImportExportMixin:ConvertToImportLoadoutEntryInfo(configID, treeID, loadoutContent);
    local success, errorText = C_ClassTalents.ImportLoadout(configID, entries, loadoutName, importText);
    if not success then return false, errorText or LOADOUT_ERROR_IMPORT_FAILED; end

    if #entries > 0 then
        SetTrue(talentsTab, 'nextNewConfigRequiresPopulatedCheck');
    end

    return true;
end

function Module:OpenInDefaultUI(level, exportString)
    local talentFrame = Util:GetTalentContainerFrame();
    if not talentFrame or not talentFrame.SetInspectString then return end
    talentFrame:SetInspectString(exportString, level);
    if not talentFrame:IsShown() then
        ShowUIPanel(talentFrame);
    end
end

local function replaceSubString(str, sStart, sEnd, replacement)
    return string.sub(str, 1, sStart - 1) .. replacement .. string.sub(str, sEnd + 1)
end

function Module:ReplaceChatMessage(message)
    if self.db.disableDetectionFromStrings then
        return (message:gsub(LEVELING_LINK_PATTERN, '%1' .. LEVELING_ICON));
    end

    local importStringPattern = '([A-Za-z0-9+/=]+)';
    local prefixPattern = '|Htalentbuild:(%d+):(%d+):$';

    local toReplace = {};

    local sStart, sEnd, importString = message:find(importStringPattern);
    local prefixExistsSomewhere = sStart and message:find(prefixPattern:gsub('%$', ''));
    local lEnd;
    while (sStart) do
        local lStart;
        if prefixExistsSomewhere then
            lStart = message:sub(lEnd or 1, sStart - 1):find(prefixPattern);
            if lStart then
                lStart = lStart + (lEnd or 1) - 1;
                lEnd = message:sub(lStart):find('|h');
                if lEnd then
                    lEnd = lEnd + lStart;
                    sEnd = math.max(lEnd, sEnd); -- sEnd must never go down, or we get into an infinite loop
                end
            end
        end

        if not lStart then
            local specID, requiredLevel;
            local valid = false;
            if importString:len() > 40 and importString:len() < 120 then
                --- A druid with lots of options picked, uses 103 characters
                --- and an empty DH uses 47
                --- the number of characters roughly corresponds to the number of talents in the class overall
                --- and is increased for the talents picked, and whether they are choice nodes, or partially purchased nodes
                valid = true;
            end
            if valid then
                valid, specID, requiredLevel = self:ParseImportString(importString);
            end
            if valid then
                self:DebugPrint('Valid import string, specID:', specID);

                table.insert(toReplace, {
                    rStart = sStart,
                    rEnd = sEnd,
                    specID = specID,
                    level = requiredLevel,
                    importString = importString,
                });
            end
        end

        sStart, sEnd, importString = message:find(importStringPattern, sEnd + 1);
    end

    for i = #toReplace, 1, -1 do
        local item = toReplace[i];
        local classID = Util.specToClassMap[item.specID];
        local className, classFileName = GetClassInfo(classID);
        local classColor = RAID_CLASS_COLORS[classFileName];
        local specName = select(2, GetSpecializationInfoByID(item.specID));
        local linkDisplayText = ('[%s]'):format((TALENT_BUILD_CHAT_LINK_TEXT or 'Talents: %s %s'):format(specName, className));
        local linkText = LinkUtil.FormatLink(LINK_TYPE, linkDisplayText, item.specID, item.level, item.importString);
        message = replaceSubString(message, item.rStart, item.rEnd, classColor:WrapTextInColorCode(linkText));
    end

    return (message:gsub(LEVELING_LINK_PATTERN, '%1' .. LEVELING_ICON));
end

local validStringsCache = {};
function Module:ParseImportString(importText)
    if validStringsCache[importText] then return unpack(validStringsCache[importText]); end
    local importStream = ExportUtil.MakeImportDataStream(importText);

    local headerValid, serializationVersion, specID, treeHash = self:ReadLoadoutHeader(importStream);
    self:DebugPrint('serialization version:', serializationVersion, 'specID:', specID)

    if (not headerValid) then
        self:DebugPrint('Invalid header');
        return false;
    end

    if (serializationVersion ~= LOADOUT_SERIALIZATION_VERSION) then
        self:DebugPrint('Invalid serialization version');
        return false;
    end

    if (not SUPPORTED_SERIALIZATION_VERSIONS[serializationVersion]) then
        self:DebugPrint('Unsupported serialization version');
        return false;
    end

    local treeID = specID and Util.specToClassMap[specID] and LTT:GetClassTreeID(Util.specToClassMap[specID]);
    if (not treeID) then
        self:DebugPrint('Invalid tree ID');
        return false;
    end

    if (not self:IsHashValid(treeHash, treeID)) then
        self:DebugPrint('Invalid tree hash');
        return false;
    end

    local valid, pointsSpent = self:ValidateLoadoutContent(importStream, treeID);
    if (not valid) then
        self:DebugPrint('Invalid loadout content');
        return false;
    end

    validStringsCache[importText] = { true, specID, pointsSpent };

    return true, specID, pointsSpent;
end

function Module:ReadLoadoutHeader(importStream)
    local headerBitWidth = self.bitWidthHeaderVersion + self.bitWidthSpecID + 128;
    local importStreamTotalBits = importStream:GetNumberOfBits();
    if (importStreamTotalBits < headerBitWidth) then
        return false, 0, 0, 0;
    end
    local serializationVersion = importStream:ExtractValue(self.bitWidthHeaderVersion);
    local specID = importStream:ExtractValue(self.bitWidthSpecID);

    -- treeHash is a 128bit hash, passed as an array of 16, 8-bit values
    local treeHash = {};
    for i = 1, 16, 1 do
        treeHash[i] = importStream:ExtractValue(8);
    end
    return true, serializationVersion, specID, treeHash;
end

local nodeCache = {};
local function GetTreeNodes(treeID)
    if not nodeCache[treeID] then
        nodeCache[treeID] = C_Traits.GetTreeNodes(treeID);
    end
    return nodeCache[treeID];
end

local treeHashCache = {}
local function GetTreeHash(treeID)
    if not treeHashCache[treeID] then
        treeHashCache[treeID] = C_Traits.GetTreeHash(treeID);
    end
    return treeHashCache[treeID];
end

function Module:ValidateLoadoutContent(importStream, treeID)
    local treeNodes = GetTreeNodes(treeID);
    local classPointsSpent, specPointsSpent = 0, 0;
    for i = 1, #treeNodes do
        local nodeSelectedValue = importStream:ExtractValue(1)
        if nodeSelectedValue == nil then
            self:DebugPrint('Invalid nodeSelected value', i);
            return false
        end

        if (nodeSelectedValue == 1) then
            local isNodePurchased = true;
            if LOADOUT_SERIALIZATION_VERSION == 2 then
                local isNodePurchasedValue = importStream:ExtractValue(1);
                if isNodePurchasedValue == nil then
                    self:DebugPrint('Invalid isNodePurchased value', i);
                    return false
                end
                isNodePurchased = isNodePurchasedValue == 1;
            end
            if isNodePurchased then
                local isPartiallyRankedValue = importStream:ExtractValue(1);
                if isPartiallyRankedValue == nil then
                    self:DebugPrint('Invalid isPartiallyRanked value', i);
                    return false
                end

                local nodeInfo = LTT:GetLibNodeInfo(treeNodes[i]);
                local isClassNode = nodeInfo and nodeInfo.isClassNode;
                local pointsSpent = nodeInfo and nodeInfo.maxRanks or 1;

                if (isPartiallyRankedValue == 1) then
                    local partialRanksPurchased = importStream:ExtractValue(self.bitWidthRanksPurchased);
                    if partialRanksPurchased == nil then
                        self:DebugPrint('Invalid partialRanksPurchased value', i);
                        return false
                    end
                    pointsSpent = partialRanksPurchased;
                end

                local isChoiceNodeValue = importStream:ExtractValue(1);
                if isChoiceNodeValue == nil then
                    self:DebugPrint('Invalid isChoiceNode value', i);
                    return false
                end
                if (isChoiceNodeValue == 1) then
                    local choiceNodeSelection = importStream:ExtractValue(2);
                    -- 0-indexed, so only 0 and 1 are valid
                    if choiceNodeSelection == nil or choiceNodeSelection > 1 then
                        self:DebugPrint('Invalid choiceNodeSelection value', i, choiceNodeSelection);
                        return false
                    end
                end

                if (isClassNode) then
                    classPointsSpent = classPointsSpent + pointsSpent;
                else
                    specPointsSpent = specPointsSpent + pointsSpent;
                end
            end
        end
    end

    local requiredLevel = math.max(10, 8 + (classPointsSpent * 2), 9 + (specPointsSpent * 2));

    local indexValuesDiff = importStream.currentIndex - #importStream.dataValues

    return indexValuesDiff == 0 or indexValuesDiff == 1, requiredLevel;
end

function Module:IsHashValid(treeHash, treeID)
    if not #treeHash == 16 then
        return false;
    end
    local expectedHash = GetTreeHash(treeID);
    local allZero = true;
    for i, value in ipairs(treeHash) do
        if value ~= 0 then
            allZero = false;
        end
        if not allZero and value ~= expectedHash[i] then
            return false;
        end
    end

    return true;
end
