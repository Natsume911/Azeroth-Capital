-- luacheck's settings for the addon (scripts/test-all.sh and the CI run
-- `luacheck addon/AzerothCapital`): the game's Lua 5.1, the globals the
-- game gives an addon (read only: an addon that wrote one would break the
-- game's own code), and the few the addon sets itself. A new game global
-- the addon reads goes in `read_globals`; nothing else is silenced.

std = "lua51"
-- Lua 5.1's own globals the game does not give an addon (no files, no
-- modules): reading one is an error in game, so luacheck says so. (`os`
-- stays: the tests' clock falls back on it where the game's is missing.)
not_globals = { "io", "package", "require", "module", "dofile", "loadfile" }
-- Long lines are the house style (sentences in code and strings).
max_line_length = false
codes = true
-- A local named as a helper of the file around it (`name`, `text`,
-- `place`, `count`: 41 of them, each read when these settings were made,
-- none hiding a bug) is the house style. Shadowing within one function
-- (421), a local defined twice (411) and everything else stay checked.
ignore = { "431", "432", "433" }

-- What the addon writes: its saved variables, the app's data (Data/AppData.lua
-- defines it), the slash command, the key bindings' names and handlers,
-- the small API for other addons.
globals = {
	"AzerothCapitalDB", "AzerothCapitalAppData", "AzerothCapitalAPI",
	-- (The starting prices of AzerothCapital_World: read once, then let go.)
	"AzerothCapitalWorldPrices",
	"AzerothCapitalWorldPace",
	"SLASH_AZEROTHCAPITAL1", "SLASH_AZEROTHCAPITAL2",
	"BINDING_HEADER_AZEROTHCAPITAL", "BINDING_NAME_AZEROTHCAPITAL_NEXT", "BINDING_NAME_AZEROTHCAPITAL_TERMINAL", "BINDING_NAME_AZEROTHCAPITAL_CLOSE",
	"BINDING_NAME_AZEROTHCAPITAL_POST", "AzerothCapital_Post",
	"AzerothCapital_Next", "AzerothCapital_Terminal", "AzerothCapital_CloseAll",
	-- The game's table of slash commands: the addon adds its own.
	SlashCmdList = { fields = { AZEROTHCAPITAL = { read_only = false } } },
}

-- What the game (Interface 16001, client 1.60.1) gives every addon, as the
-- addon uses it; and the world catalogue's table (AzerothCapital_World).
read_globals = {
	"AzerothCapitalWorldData",
	"ATTACHMENTS_MAX_RECEIVE", "AUCTION_EXPIRED_MAIL_SUBJECT", "AUCTION_REMOVED_MAIL_SUBJECT", "Ambiguate",
	"AuctionHouseFrame", "AuctionHouseFrameDisplayMode", "AuctionHouseFrameMixin",
	"AuctionHouseMultisellProgressFrame", "AuctionHouseUtil", "Auctionator", "AuctionatorSaleItemFrame",
	"AuctionatorSellingFrame", "BUYBACK", "BUYBACK_ITEMS_PER_PAGE", "BackdropTemplateMixin", "BankFrame",
	"BuyMerchantItem", "PickupMerchantItem", "LOCALIZED_CLASS_NAMES_MALE", "C_AddOns", "C_AuctionHouse", "C_CVar", "C_Calendar", "C_ChatInfo", "C_ClassTalents",
	"C_Container", "C_CurrencyInfo", "C_DateAndTime", "C_EncounterJournal", "C_EventUtils", "C_GameRules",
	"C_Item", "C_Map", "C_MapExplorationInfo", "C_MerchantFrame", "C_PartyInfo", "C_PlayerInteractionManager", "C_QuestLog",
	"C_Reputation", "C_RestrictedActions", "C_Spell", "C_SuperTrack", "C_TaxiMap", "C_Timer", "C_TooltipInfo",
	"C_TradeSkillUI", "C_Traits", "CalendarFrame", "ChatEdit_GetActiveWindow", "ChatEdit_InsertLink",
	"ChatFontNormal", "ChatFrameUtil", "ChatFrame_OpenChat", "ClassTrainerFrame",
	"ContainerFrameUtil_EnumerateContainerFrames", "ContainerFrame_GenerateFrame", "CreateFont", "CreateFrame", "CreateVector2D",
	"DeleteCursorItem", "ERR_AUCTION_EXPIRED_S", "ERR_AUCTION_SOLD_S", "ERR_TRADE_CANCELLED",
	"ERR_TRADE_COMPLETE", "Enum", "EventRegistry", "GameFontHighlightSmall", "GameFontNormal",
	"GameFontNormalSmall", "GameTooltip", "GetAddOnCPUUsage", "GetAddOnInfo", "GetAddOnMemoryUsage",
	"GetAddOnMetadata", "GetBuildInfo", "GetCVar", "GetCVarBool", "GetChannelList", "GetChannelName", "JoinTemporaryChannel", "LeaveChannelByName",
	"SetCVar", "SetOverrideBinding", "ClearOverrideBindings", "GetBindingKey", "GetBindingText", "StaticPopup_Visible",
	"ClickTradeButton", "CursorHasItem", "ClearCursor", "InitiateTrade", "FriendsFrame_ShowDropdown", "SetItemRef", "DEFAULT_CHAT_FRAME",
	"C_FriendList", "StaticPopup_Hide", "ChatFrame_AddMessageEventFilter", "ERR_CHAT_PLAYER_NOT_FOUND_S", "ERR_FRIEND_ONLINE_SS", "GetCoinTextureString", "RETRIEVING_ITEM_INFO", "ITEM_SPELL_KNOWN",
	"GetCritChance", "GetCurrentRegionName", "GetCursorInfo", "GetCursorPosition", "GetGameMessageInfo",
	"GetHitModifier", "GetInboxHeaderInfo", "GetInboxInvoiceInfo", "GetInboxItem", "GetInboxNumItems", "GetSendMailMoney",
	"GetInstanceInfo", "GetInventoryItemID", "GetInventoryItemLink", "GetItemCount", "GetItemIcon",
	"GetItemInfo", "GetItemInfoInstant", "GetItemSpell", "GetItemStats", "GetLocale", "GetLootSlotInfo",
	"GetLootSlotLink", "GetLootSlotType", "GetLootSourceInfo", "GetMerchantItemCostInfo",
	"GetMerchantItemCostItem", "GetMerchantItemID", "GetMerchantItemMaxStack", "GetMerchantNumItems",
	"GetAutoCompleteRealms", "GetMoney", "GetNormalizedRealmName", "GetNumAddOns", "GetNumBuybackItems", "GetBuybackItemInfo", "GetBuybackItemLink", "GetNumGroupMembers", "GetNumLootItems",
	"GetNumTalentTabs", "GetNumTalents", "GetNumTrainerServices", "GetPhysicalScreenSize",
	"GetPlayerTradeMoney", "GetProfessionInfo", "GetProfessions", "GetQuestID", "GetRealZoneText",
	"GetRealmName", "GetRepairAllCost", "GetScreenHeight", "GetScreenWidth", "GetServerTime",
	"GetSpecialization", "GetSpecializationInfo", "GetSpellBonusDamage", "GetSpellBonusHealing",
	"GetSpellCritChance", "GetSpellDescription", "GetSpellInfo", "GetSubZoneText", "GetTalentInfo",
	"GetTalentTabInfo", "GetTargetTradeMoney", "GetTime", "GetTradePlayerItemInfo", "GetTradePlayerItemLink",
	"GetTradeTargetItemInfo", "GetTradeTargetItemLink", "BuyTrainerService", "GetTrainerServiceCost", "GetTrainerServiceInfo",
	"GetTrainerServiceItemLink", "GetTrainerServiceSkillReq", "GetTrainerServiceStepIndex", "GetUnitSpeed",
	"GetZoneText", "HasNewMail", "ITEM_ACCOUNTBOUND", "ITEM_BIND_ON_PICKUP", "ITEM_BIND_QUEST",
	"ITEM_BNETACCOUNTBOUND", "ITEM_DISENCHANT_ANY_SKILL", "ITEM_DISENCHANT_MIN_SKILL",
	"ITEM_DISENCHANT_NOT_DISENCHANTABLE", "ITEM_SOULBOUND", "InCombatLockdown", "InRepairMode", "InterfaceOptions_AddCategory",
	"InviteUnit", "IsAddOnLoaded", "IsEquippedItem", "IsFishingLoot", "IsInGroup", "IsInGuild", "IsInInstance",
	"IsInRaid", "IsMacClient", "IsPlayerSpell", "IsResting", "IsShiftKeyDown", "IsTradeskillTrainer",
	"ItemLocation", "ContainerFrameCombinedBagsMixin", "issecurevariable", "issecrettable", "canaccesstable", "ScriptErrorsFrame", "BugGrabber", "WorldFrame", "GetPhysicalScreenSize", "LE_PARTY_CATEGORY_INSTANCE", "LoadAddOn", "MERCHANT_ITEMS_PER_PAGE", "MailFrame",
	"MerchantFrame", "MerchantSellAllJunkButton", "Minimap", "PRICE_DISPLAY_WIDTH", "PlaySound", "ProfessionsFrame", "RaidNotice_AddMessage", "ReagentsFromBankAllowed",
	"RaidWarningFrame", "ReloadUI", "SOUNDKIT", "ScrollUtil", "Settings", "TRADE_ENCHANT_SLOT", "TakeInboxItem",
	"TakeInboxMoney", "TomTom", "TooltipDataProcessor", "TradeFrame", "TradeSkillFrame", "UIErrorsFrame",
	"UIFrameFadeOut", "UIParent", "UISpecialFrames", "UiMapPoint", "UnitArmor", "UnitAttackPower",
	"UnitCharacterPoints", "UnitCastingInfo", "UnitClass", "UnitFactionGroup", "UnitGUID", "UnitHealthMax", "UnitInParty",
	"UnitInRaid", "UnitIsAFK", "UnitIsDead", "UnitIsGroupAssistant", "UnitIsGroupLeader", "UnitLevel",
	"UnitName", "UnitPowerMax", "UnitRace", "UnitStat", "UnitXP", "UnitXPMax", "UpdateAddOnCPUUsage",
	"UpdateAddOnMemoryUsage", "WorldMapFrame", "date", "debugprofilestop", "getprinthandler", "hooksecurefunc",
	"issecretvalue", "setprinthandler", "strsplit", "time",
}
