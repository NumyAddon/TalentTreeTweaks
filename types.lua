--- @meta _

--- @class TTT_Util_LoadoutContent
--- @field isNodeSelected boolean
--- @field isNodeGranted boolean|nil # only present in V2
--- @field isPartiallyRanked boolean
--- @field partialRanksPurchased number
--- @field isChoiceNode boolean
--- @field choiceNodeSelection number
--- @field nodeID number

--- @class TTT_MiscFixes_MenuElementFrame: Frame
--- @field GetElementDescription? fun(self: TTT_MiscFixes_MenuElementFrame): ElementMenuDescriptionProxy

--- @class TTT_MiscFixes_MenuLink
--- @field frame TTT_MiscFixes_MenuElementFrame
--- @field point FramePoint
--- @field relativeTo ScriptRegion
--- @field relativePoint FramePoint
--- @field x number
--- @field y number

--- @class TTT_MiscFixes_LoadoutRadio
--- @field configID number
--- @field slot number # index in the menu's layout chain
--- @field frame TTT_MiscFixes_MenuElementFrame
