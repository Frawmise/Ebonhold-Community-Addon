local _, addonTable = ...;
local zc = addonTable.zc;

KM_NULL_STATE	= 0;
KM_PREQUERY		= 1;
KM_INQUERY		= 2;
KM_POSTQUERY	= 3;
KM_ANALYZING	= 4;
KM_SETTINGSORT	= 5;

local gAllScans = {};

local BIGNUM = 999999999999;

local ATR_SORTBY_NAME_ASC = 0;
local ATR_SORTBY_NAME_DES = 1;
local ATR_SORTBY_PRICE_ASC = 2;
local ATR_SORTBY_PRICE_DES = 3;

-----------------------------------------

AtrScan = {};
AtrScan.__index = AtrScan;

-----------------------------------------

AtrSearch = {};
AtrSearch.__index = AtrSearch;

-----------------------------------------
-- Prices by item id + affix (Ebonhold edition). Every auction's link holds the item id (each Torment version has
-- its own) and the affix (the link's suffix field). Kept next to the name prices, which everything else uses.

function Atr_EB_Key (link)
	if (type (link) ~= "string") then return nil; end
	local id, sfx = link:match ("item:(%-?%d+):%-?%d+:%-?%d+:%-?%d+:%-?%d+:%-?%d+:(%-?%d+)");
	if (not id) then id, sfx = link:match ("item:(%d+)"), "0"; end
	if (not id) then return nil; end
	sfx = tonumber (sfx) or 0;
	return (sfx ~= 0) and (id..":"..sfx) or id, tonumber (id), sfx;
end

-- lowest per key in "low", and per item id over all its affixed auctions in "any"
function Atr_EB_NoteLow (low, any, link, itemPrice)
	if (not itemPrice or itemPrice <= 0) then return; end
	local key, id, sfx = Atr_EB_Key (link);
	if (not key) then return; end
	if (low[key] == nil or itemPrice < low[key]) then low[key] = itemPrice; end
	if (sfx ~= 0 and (any[id] == nil or itemPrice < any[id])) then any[id] = itemPrice; end
end

function Atr_EB_StoreLow (low, any)
	if (not gAtr_IdDB) then return 0; end
	local now, n = time(), 0;
	for key, p in pairs (low) do gAtr_IdDB[key] = { p, now }; n = n + 1; end
	for id, p in pairs (any) do gAtr_IdDB[id..":any"] = { p, now }; end
	return n;
end

-- price, when seen, cheapest with any affix (+ when), has an affix
function Atr_EB_IdPrice (link)
	if (not gAtr_IdDB) then return nil; end
	local key, id, sfx = Atr_EB_Key (link);
	if (not key) then return nil; end
	local e, a = gAtr_IdDB[key], (sfx ~= 0) and gAtr_IdDB[id..":any"] or nil;
	return e and e[1], e and e[2], a and a[1], a and a[2], sfx ~= 0;
end

-- Torment versions share their name with the normal item (gems, glyphs, gear ...): only the item id tells them
-- apart (version n = n x 1,000,000 + the item's id). 0 for the normal item.
-- What each version is called: the number in the id is a version, not the Torment level (on Ebonhold version 4
-- is "Torment X"). The name is read from the game itself - the item's own tooltip says it ("Torment X") - the
-- first time an item of that version is seen, so new or renamed versions need no change here. Only items the
-- game already knows are read (asking for an unknown one can stall the client).
local gTierName = {};
local tierTip;
local function LearnTierName (tier, id)
	if (gTierName[tier] or not GetItemInfo (id)) then return; end
	if (not tierTip) then
		tierTip = CreateFrame ("GameTooltip", "Atr_EB_TierTip", nil, "GameTooltipTemplate");
		tierTip:SetOwner (WorldFrame, "ANCHOR_NONE");
	end
	tierTip:ClearLines ();
	tierTip:SetHyperlink ("item:"..id);
	for i = 2, math.min (5, tierTip:NumLines () or 0) do
		local fs = _G["Atr_EB_TierTipTextLeft"..i];
		local t = fs and fs:GetText ();
		local name = t and t:match ("^Torment ([IVXLC]+)$");
		if (name) then gTierName[tier] = name; return; end
	end
end

function Atr_EB_Tier (link)
	local id = type (link) == "string" and tonumber (link:match ("item:(%d+)"));
	local tier = (id and id >= 1000000) and math.floor (id / 1000000) or 0;
	if (tier > 0) then pcall (LearnTierName, tier, id); end
	return tier, id;
end

-- the text a list shows after the name of a Torment version: the name the game gives it, or "version n" until
-- an item of that version has been seen
function Atr_EB_TierLabel (tier)
	if (not tier or tier == 0) then return ""; end
	return " |cFFFF7F3F("..(gTierName[tier] and ("Torment "..gTierName[tier]) or ("Torment version "..tier))..")|r";
end

-----------------------------------------

function Atr_NewSearch (itemName, exact, rescanThreshold, callback)

	local srch = {};
	setmetatable (srch, AtrSearch);
	srch:Init (itemName, exact, rescanThreshold, callback);

	return srch;
end

-----------------------------------------

function AtrSearch:Init (searchText, exact, rescanThreshold, callback)

	if (searchText == nil) then
		searchText = "";
	end

	self.origSearchText = searchText;

	if (not exact) then
		if (zc.StringStartsWith (searchText, "\"") and zc.StringEndsWith (searchText, "\"")) then
			searchText = string.sub (searchText, 2, searchText:len()-1);
			exact = true;
		end
	end

	self.searchText			= searchText;
	self.exact				= exact;
	self.processing_state	= KM_NULL_STATE
	self.current_page		= -1
	self.items				= {};
	self.query				= Atr_NewQuery();
	self.sortedScans		= nil;
	self.sortHow			= ATR_SORTBY_PRICE_ASC;
	self.callback			= callback;

	if (exact) then

		if (rescanThreshold and rescanThreshold > 0) then
			local scan = Atr_FindScan (searchText);
			if (scan and (time() - scan.whenScanned) <= rescanThreshold) then
				self.items[searchText] = scan;
			end
		end

		if (not self.items[searchText]) then
			self.items[searchText] = Atr_FindScanAndInit (searchText);
		end

	end

end

-----------------------------------------

function Atr_FindScanAndInit (itemName)

	return Atr_FindScan (itemName, true);
end

-----------------------------------------

function Atr_FindScan (itemName, init)

	if (itemName == nil or itemName == "") then
		itemName = "nil";
	end

	local itemNameLC = string.lower (itemName);

	if (gAllScans[itemNameLC] == nil) then

		local scn = {};
		setmetatable (scn, AtrScan);
		scn:Init (itemName);

		gAllScans[itemNameLC] = scn;
	elseif (init) then
		gAllScans[itemNameLC]:Init (itemName);
	end

	return gAllScans[itemNameLC];
end

-----------------------------------------

function Atr_ClearScanCache ()

--	zc.msg_red ("Clearing Scan Cache");

	for a,_ in pairs (gAllScans) do
		if (a ~= "nil") then
			gAllScans[a] = nil;
		end
	end

end

-----------------------------------------

function AtrScan:Init (itemName)
	self.itemName			= itemName;
	self.itemLink			= nil;
	self.texture            = nil;
	self.scanData			= {};
	self.sortedData			= {};
	self.whenScanned		= 0;
	self.lowprices			= {BIGNUM, BIGNUM, BIGNUM};
	self.absoluteBest		= nil;
	self.itemClass			= 0;
	self.itemSubclass		= 0;
	self.yourBestPrice		= nil;
	self.yourWorstPrice		= nil;
	self.numYourSingletons	= 0;
	self.itemTextColor 		= { 1.0, 1.0, 1.0 };
	self.searchText			= nil;

	self:UpdateItemLink (Atr_GetItemLink (itemName));
end

-----------------------------------------

function AtrScan:UpdateItemLink (itemLink)

	self.itemLink = itemLink;

	if (itemLink) then

		Atr_AddToItemLinkCache (self.itemName, itemLink);

		local _, _, quality, _, _, sType, sSubType = GetItemInfo(itemLink);

		self.itemQuality	= quality;
		self.itemClass		= Atr_ItemType2AuctionClass (sType);
		self.itemSubclass	= Atr_SubType2AuctionSubclass (self.itemClass, sSubType);

		self.itemTextColor = { 1.0, 1.0, 1.0 };

		if (quality == 0)	then	self.itemTextColor = { 0.6, 0.6, 0.6 };	end
		if (quality == 2)	then	self.itemTextColor = { 0.2, 1.0, 0.0 };	end
		if (quality == 3)	then	self.itemTextColor = { 0.0, 0.5, 1.0 };	end
		if (quality == 4)	then	self.itemTextColor = { 0.7, 0.3, 1.0 };	end
	end

end


-----------------------------------------

function AtrSearch:NumScans()

	if (self.sortedScans) then
		return #self.sortedScans;
	end

	local count = 0;
	for _,_ in pairs (self.items) do
		count = count + 1;
	end

	return count;
end

-----------------------------------------

function AtrSearch:NumSortedScans()

	if (self.sortedScans) then
		return #self.sortedScans;
	end

	return 0;
end

-----------------------------------------

function AtrSearch:GetFirstScan()

	if (self.sortedScans) then
		return self.sortedScans[1];
	end

	local _, scn = next(self.items);
	return scn;

end


-----------------------------------------

function AtrSearch:Start ()

    if (self.searchText == "") then
        return;
    end

	if (Atr_IsCompoundSearch (self.searchText)) then

		local _, itemClass, _, minIlvl = Atr_ParseCompoundSearch (self.searchText);

		if (itemClass == 0 and not minIlvl) then		-- an item level range alone is fine (all categories)
			Atr_Error_Display (ZT("The first part of this compound\n\nsearch is not a valid category."));
			return;
		end

		self.sortHow = ATR_SORTBY_PRICE_DES;

	end

	self.processing_state = KM_SETTINGSORT;
    -- mark when this search started so callers can enforce a hard timeout
    self.started_when = (gAtr_ptime or 0);

	SortAuctionClearSort ("list");

	BrowseName:SetText (self.searchText);		-- not necessary but nice when user switches to Browse tab

    self.current_page		= 0;
    self.processing_state	= KM_PREQUERY;
    -- entering PREQUERY so a watchdog can measure stall time per stage
    self.prequery_when     = (gAtr_ptime or 0);

    self:Continue();

end

-----------------------------------------

function AtrSearch:Abort ()

	if (self.processing_state == KM_NULL_STATE) then
		return;
	end

	self.processing_state = KM_NULL_STATE;
	self:Init();
end

-----------------------------------------

function AtrSearch:CheckForDuplicatePage ()

	local isDup = self.query:CheckForDuplicatePage(self.current_page);

	if (isDup) then
--		zc.msg_red ("DUPLICATE PAGE FOUND: ", "  current_page: ", self.current_page, "  numDupPages: ", self.query.numDupPages);

		self.current_page	= self.current_page - 1;   -- requery the page

		self.processing_state = KM_PREQUERY;
        -- entering PREQUERY again after detecting duplicate page
        self.prequery_when   = (gAtr_ptime or 0);
	end

	return isDup;
end


-----------------------------------------

function AtrSearch:AnalyzeResultsPage()

	self.processing_state = KM_ANALYZING;

	if (self.query.numDupPages > 10) then 	 -- hopefully this will never happen but need check to avoid looping
		return true;						 -- done
	end


	local numBatchAuctions, totalAuctions = GetNumAuctionItems("list");

	-- (no cap on the number of results: a whole category or "Tome of Echo:" is read page by page)
	if (totalAuctions >= 50) then
		Atr_SetMessage (string.format ("Scanning auctions: page %d of %d", self.current_page, math.ceil (totalAuctions / 50)));
	end

	-- analyze

	local numNilOwners = 0;

	if (numBatchAuctions > 0) then


		for x = 1, numBatchAuctions do

			local name, texture, count, _, _, _, _, _, buyoutPrice, _, _, owner = GetAuctionItemInfo("list", x);
			local link = GetAuctionItemLink ("list", x);

			if (owner == nil) then
				numNilOwners = numNilOwners + 1;
			end

			-- an item the game hasn't loaded yet: its name from the item itself, or skip it
			if (name == nil and link) then
				name, _, _, _, _, _, _, _, _, texture = GetItemInfo (link);
			end

			-- item level range (Advanced Search): checked here, the server only knows the required level
			local levelOK = true;
			if (name and (self.minIlvl or self.maxIlvl)) then
				local ilvl = link and select (4, GetItemInfo (link));
				levelOK = ilvl ~= nil and ilvl >= (self.minIlvl or 0) and ilvl <= (self.maxIlvl or 99999);
			end

			local exactMatch = name and zc.StringSame (name, self.searchText);

			-- every auction found refreshes its id price (whatever this search shows)
			if (name and buyoutPrice and buyoutPrice > 0) then
				self.keyLow = self.keyLow or {};
				self.anyLow = self.anyLow or {};
				Atr_EB_NoteLow (self.keyLow, self.anyLow, link, math.floor (buyoutPrice / math.max (1, count or 1)));
			end

			-- Sell page: only auctions of exactly the item being sold (same Torment version and affix)
			if (name and self.exact and gAtr_SellOnlyKey and string.lower (name) == gAtr_SellOnlyKey.name) then
				self.filtered = true;
				if (Atr_EB_Key (link) ~= gAtr_SellOnlyKey.key) then levelOK = false; end
			end

			if (name and levelOK and (exactMatch or not self.exact)) then

				-- one row per Torment version: same name, own item id. The row keeps the real name (searches and
				-- buying ask the server by name) and knows its version (buying checks the item id too).
				local tier, aid = Atr_EB_Tier (link);
				local vkey = (tier > 0) and (name.."\001"..tier) or name;

				if (self.items[vkey] == nil) then
					if (tier > 0) then
						local scn = setmetatable ({}, AtrScan);
						scn:Init (name);
						self.items[vkey] = scn;
					else
						self.items[vkey] = Atr_FindScanAndInit (name);
					end
					self.items[vkey].texture = texture;
					self.items[vkey].tier = tier;
					self.items[vkey].itemId = aid;
				end
                if self.items[vkey].texture and texture ~= self.items[vkey].texture then
                    vkey = vkey .. " "
                    if (self.items[vkey] == nil) then
                        self.items[vkey] = (tier > 0) and setmetatable ({}, AtrScan) or Atr_FindScanAndInit (name .. " ");
                        if (tier > 0) then self.items[vkey]:Init (name); end
                        self.items[vkey].texture = texture
                        self.items[vkey].tier = tier;
                        self.items[vkey].itemId = aid;
                    end
                end

				local curpage = (tonumber(self.current_page)-1);

				local scn = self.items[vkey];

				scn:AddScanItem (name, count, buyoutPrice, owner, 1, curpage);

				if (scn.itemLink == nil or self.itemClass == nil) then
					scn:UpdateItemLink (GetAuctionItemLink("list", x));
				end

				if (self.callback) then
					self.callback (x, numBatchAuctions, count, buyoutPrice, owner);
				end

			end
		end
	end

	local done = (numBatchAuctions < 50);

	if (not done) then
        self.processing_state = KM_PREQUERY;
        -- entering PREQUERY to request next page
        self.prequery_when   = (gAtr_ptime or 0);
    end

	return done;
end

-----------------------------------------

function AtrScan:AddScanItem (_name, stackSize, buyoutPrice, owner, numAuctions, curpage)

	local sd = {};

	if (numAuctions == nil) then
		numAuctions = 1;
	end

	for _ = 1, numAuctions do
		sd["stackSize"]		= stackSize;
		sd["buyoutPrice"]	= buyoutPrice;
		sd["owner"]			= owner;
		sd["pagenum"]		= curpage;

		tinsert (self.scanData, sd);

		if (buyoutPrice) then
			local itemPrice = math.floor (buyoutPrice / stackSize);

			Atr_AddToLowPrices (self.lowprices, itemPrice);
		end
	end

end


-----------------------------------------

function AtrScan:AddSDXToScan (price, owner, volume)	-- helper function for AddExternalDataToScan

	local sd = {};

	if (price and price > 0) then
		sd["stackSize"]		= 1;
		sd["buyoutPrice"]	= price;
		sd["owner"]			= owner;

		if (volume) then
			sd["volume"] = volume;
		end

		tinsert (self.scanData, sd);
	end

end

-----------------------------------------

function AtrScan:AddExternalDataToScan ()

	if (self.itemLink == nil) then
		return;
	end

	-- Wowecon

	if (Wowecon and Wowecon.API) then

		local priceG, volG = Wowecon.API.GetAuctionPrice_ByLink (self.itemLink, Wowecon.API.GLOBAL_PRICE)
		local priceS, volS = Wowecon.API.GetAuctionPrice_ByLink (self.itemLink, Wowecon.API.SERVER_PRICE)

		self:AddSDXToScan (priceG, "__wowEconG", volG);
		self:AddSDXToScan (priceS, "__wowEconS", volS);

	end

	-- GoingPrice Wowhead

	local id = zc.ItemIDfromLink (self.itemLink);

	id = tonumber(id);

	if (GoingPrice_Wowhead_Data and GoingPrice_Wowhead_Data[id] and GoingPrice_Wowhead_SV._index) then
		local index = GoingPrice_Wowhead_SV._index["Buyout price"];

		if (index ~= nil) then
			local price = GoingPrice_Wowhead_Data[id][index];

			self:AddSDXToScan (price, "__wowHead");
		end
	end

	-- GoingPrice Allakhazam

	if (GoingPrice_Allakhazam_Data and GoingPrice_Allakhazam_Data[id] and GoingPrice_Allakhazam_SV._index) then
		local index = GoingPrice_Allakhazam_SV._index["Median"];

		if (index ~= nil) then
			local price = GoingPrice_Allakhazam_Data[id][index];

			self:AddSDXToScan (price, "__allakhazam");
		end
	end

	-- most recent historical price

	local price = Atr_Process_Historydata();
	if (price ~= nil) then
		self:AddSDXToScan (price, "__atrLast");
	end

end

-----------------------------------------

function AtrScan:SubtractScanItem (_name, stackSize, buyoutPrice)

	for i,sd in ipairs (self.scanData) do

		if (sd.stackSize == stackSize and sd.buyoutPrice == buyoutPrice) then

			tremove (self.scanData, i);
			return;
		end
	end

end

-----------------------------------------

function Atr_IsCompoundSearch (searchString)

	return zc.StringContains (searchString, ">") or zc.StringContains (searchString, "/");
end

-----------------------------------------

function Atr_ParseCompoundSearch (searchString)

	local delim = "/";

	if (zc.StringContains (searchString, ">")) then
		delim = ">";
	end

	local tbl	= { strsplit (delim, searchString) };

	local queryString	= "";
	local itemClass		= 0;
	local itemSubclass	= 0;
	local minLevel		= nil;
	local maxLevel		= nil;
	local prevWasItemClass;

	for n = 1,#tbl do
		local s = tbl[n];

		local handled = false;

		if (not handled and tonumber(s)) then
			if (minLevel == nil) then
				minLevel = tonumber(s);
			elseif (maxLevel == nil) then
				maxLevel = tonumber(s);
			end

			handled = true;
			prevWasItemClass = false;
		end

		if (not handled and prevWasItemClass and itemSubclass == 0) then
			itemSubclass = Atr_SubType2AuctionSubclass (itemClass, s);
			if (itemSubclass > 0) then
				handled = true;
				prevWasItemClass = false;
			end
		end

		if (not handled and itemClass == 0) then

			itemClass = Atr_ItemType2AuctionClass (s);

			if (itemClass > 0) then
				prevWasItemClass = true;
				handled = true;
			end
		end

		if (not handled) then
			queryString = s;
		end
	end

	return queryString, itemClass, itemSubclass, minLevel, maxLevel;
end

-----------------------------------------

function AtrSearch:Continue()

	if (CanSendAuctionQuery()) then

		self.processing_state = KM_INQUERY;

		local queryString = self.searchText;

--	zc.md (queryString.."  page:"..self.current_page);

		local itemClass		= 0;
		local itemSubclass	= 0;
		local minLevel		= nil;
		local maxLevel		= nil;

		if (self.exact) then
			local scn = self:GetFirstScan();
			itemClass		= scn.itemClass;
			itemSubclass	= scn.itemSubclass;
		end

		if (Atr_IsCompoundSearch(queryString)) then

			queryString, itemClass, itemSubclass, minLevel, maxLevel = Atr_ParseCompoundSearch (queryString);

			-- the numbers of a compound search are an ITEM level range: filtered on our side
			self.minIlvl, self.maxIlvl = minLevel, maxLevel;
			if (self.minIlvl and not self.maxIlvl) then self.maxIlvl = 99999; end
			minLevel, maxLevel = nil, nil;
		end

		queryString = zc.UTF8_Truncate (queryString,63);	-- attempting to reduce number of disconnects

		QueryAuctionItems (queryString, minLevel, maxLevel, nil, itemClass, itemSubclass, self.current_page, nil, nil);

		self.query_sent_when	= gAtr_ptime;
		self.processing_state	= KM_POSTQUERY;
		self.current_page		= self.current_page + 1;
	end

end

-----------------------------------------

local gSortScansBy;

-----------------------------------------

local function Atr_SortScans (x, y)

	if (gSortScansBy == ATR_SORTBY_NAME_ASC) then		return string.lower (x.itemName) < string.lower (y.itemName);	end
	if (gSortScansBy == ATR_SORTBY_NAME_DES) then		return string.lower (x.itemName) > string.lower (y.itemName);	end

	local xprice = 0;
	local yprice = 0;

	if (x.absoluteBest) then	xprice = zc.round(x.absoluteBest.buyoutPrice/x.absoluteBest.stackSize);		end;
	if (y.absoluteBest) then	yprice = zc.round(y.absoluteBest.buyoutPrice/y.absoluteBest.stackSize);		end;

	if (gSortScansBy == ATR_SORTBY_PRICE_ASC) then		return xprice < yprice;		end
	if (gSortScansBy == ATR_SORTBY_PRICE_DES) then		return xprice > yprice;		end

end

-----------------------------------------

function AtrSearch:Finish()

	local finishTime = time();

	self.processing_state	= KM_NULL_STATE;
	self.current_page		= -1;
	self.query_sent_when	= nil;

	self.sortedScans = nil;

	local x = 1;
	self.sortedScans = {};

	for _,scn in pairs (self.items) do

		self.sortedScans[x] = scn;
		x = x + 1;

		scn.whenScanned		= finishTime;
		scn.searchText		= self.searchText;

		scn:CondenseAndSort ();

		-- update the fullscan DB

		local newprice = Atr_CalcNewDBprice (scn.itemName, scn.lowprices);

		-- a Sell page list holds one version only: it doesn't set the price of the whole name
		if (newprice > 0 and not self.filtered) then
			if (scn.itemQuality + 1 >= AUCTIONATOR_SCAN_MINLEVEL) then
				gAtr_ScanDB[scn.itemName] = newprice;
				if (gAtr_SeenDB) then gAtr_SeenDB[scn.itemName] = time(); end
			end
		end
	end

	if (self.keyLow) then
		Atr_EB_StoreLow (self.keyLow, self.anyLow or {});
	end

	Atr_ClearBrowseListings();

	gSortScansBy = self.sortHow;
	table.sort (self.sortedScans, Atr_SortScans);

end

-----------------------------------------

function AtrSearch:ClickPriceCol()

	if (self.sortHow == ATR_SORTBY_PRICE_ASC) then
		self.sortHow = ATR_SORTBY_PRICE_DES;
	else
		self.sortHow = ATR_SORTBY_PRICE_ASC;
	end

	gSortScansBy = self.sortHow;
	table.sort (self.sortedScans, Atr_SortScans);

end

-----------------------------------------

function AtrSearch:ClickNameCol()

	if (self.sortHow == ATR_SORTBY_NAME_ASC) then
		self.sortHow = ATR_SORTBY_NAME_DES;
	else
		self.sortHow = ATR_SORTBY_NAME_ASC;
	end

	gSortScansBy = self.sortHow;
	table.sort (self.sortedScans, Atr_SortScans);
end

-----------------------------------------

function AtrSearch:UpdateArrows()

	Atr_Col1_Heading_ButtonArrow:Hide();
	Atr_Col3_Heading_ButtonArrow:Hide();

	if (self.sortHow == ATR_SORTBY_PRICE_ASC) then
		Atr_Col1_Heading_ButtonArrow:Show();
		Atr_Col1_Heading_ButtonArrow:SetTexCoord(0, 0.5625, 0, 1.0);
	elseif (self.sortHow == ATR_SORTBY_PRICE_DES) then
		Atr_Col1_Heading_ButtonArrow:Show();
		Atr_Col1_Heading_ButtonArrow:SetTexCoord(0, 0.5625, 1.0, 0);
	elseif (self.sortHow == ATR_SORTBY_NAME_ASC) then
		Atr_Col3_Heading_ButtonArrow:Show();
		Atr_Col3_Heading_ButtonArrow:SetTexCoord(0, 0.5625, 0, 1.0);
	elseif (self.sortHow == ATR_SORTBY_NAME_DES) then
		Atr_Col3_Heading_ButtonArrow:Show();
		Atr_Col3_Heading_ButtonArrow:SetTexCoord(0, 0.5625, 1.0, 0);
	end
end

-----------------------------------------

function Atr_ClearBrowseListings()

	local start = time();

	while (time() - start < 5) do

		if (CanSendAuctionQuery()) then
			QueryAuctionItems("xyzzy", 43, 43, 0, 7, 0);
			break;
		end
	end

end

-----------------------------------------

function Atr_SortAuctionData (x, y)

	return x.itemPrice < y.itemPrice;

end

-----------------------------------------

function AtrScan:CondenseAndSort ()

	----- Condense the scan data into a table that has only a single entry per stacksize/price combo

	self.sortedData	= {};

	local conddata = {};

	for _,sd in ipairs (self.scanData) do

		local ownerCode = "x";
		local dataType  = "n";		-- normal

		if (sd.owner == UnitName("player")) then
			ownerCode = "y";
--		elseif (Atr_IsMyToon (sd.owner)) then
--			ownerCode = sd.owner;
		elseif (sd.owner == "__wowEconG") then
			dataType = "eg";
		elseif (sd.owner == "__wowEconS") then
			dataType = "es";
		elseif (sd.owner == "__wowHead") then
			dataType = "h";
		elseif (sd.owner == "__allakhazam") then
			dataType = "k";
		elseif (sd.owner == "__atrLast") then
			dataType = "a";
		end

		local key = "_"..sd.stackSize.."_"..sd.buyoutPrice.."_"..ownerCode..dataType;

		if (conddata[key]) then
			conddata[key].count		= conddata[key].count + 1;
			conddata[key].minpage 	= zc.Min (conddata[key].minpage, sd.pagenum);
			conddata[key].maxpage 	= zc.Max (conddata[key].maxpage, sd.pagenum);
		else
			local data = {};

			data.stackSize 		= sd.stackSize;
			data.buyoutPrice	= sd.buyoutPrice;
			data.itemPrice		= sd.buyoutPrice / sd.stackSize;
			data.minpage		= sd.pagenum;
			data.maxpage		= sd.pagenum;
			data.count			= 1;
			data.type			= dataType;
			data.yours			= (ownerCode == "y");

			if (ownerCode ~= "x" and ownerCode ~= "y") then
				data.altname = ownerCode;
			end

			if (sd.volume) then
				data.volume = sd.volume;
			end

			conddata[key] = data;
		end

	end

	----- create a table of these entries

	local n = 1;

	for _,v in pairs (conddata) do
		self.sortedData[n] = v;
		n = n + 1;
	end

	-- sort the table by itemPrice

	table.sort (self.sortedData, Atr_SortAuctionData);

	-- analyze and store some info about the data

	self:AnalyzeSortData ();

end

-----------------------------------------

function AtrScan:AnalyzeSortData ()

	self.absoluteBest			= nil;
	self.bestPrices				= {};		-- a table with one entry per stacksize that is the cheapest auction for that particular stacksize
	self.numMatches				= 0;
	self.numMatchesWithBuyout	= 0;
	self.hasStack				= false;
	self.yourBestPrice			= nil;
	self.yourWorstPrice			= nil;
	self.numYourSingletons		= 0;

	----- find the best price per stacksize and overall -----

	for _,sd in ipairs(self.sortedData) do

		if (sd.type == "n") then

			self.numMatches = self.numMatches + 1;

			if (sd.itemPrice > 0) then

				self.numMatchesWithBuyout = self.numMatchesWithBuyout + 1;

				if (self.bestPrices[sd.stackSize] == nil or self.bestPrices[sd.stackSize].itemPrice >= sd.itemPrice) then
					self.bestPrices[sd.stackSize] = sd;
				end

				if (self.absoluteBest == nil or self.absoluteBest.itemPrice > sd.itemPrice) then
					self.absoluteBest = sd;
				end

				if (sd.yours) then
					if (self.yourBestPrice == nil or self.yourBestPrice > sd.itemPrice) then
						self.yourBestPrice = sd.itemPrice;
					end

					if (self.yourWorstPrice == nil or self.yourWorstPrice < sd.itemPrice) then
						self.yourWorstPrice = sd.itemPrice;
					end

					if (sd.stackSize == 1) then
						self.numYourSingletons = self.numYourSingletons + sd.count;
					end
				end
			end

			if (sd.stackSize > 1) then
				self.hasStack = true;
			end
		end
	end
end

-----------------------------------------

function AtrScan:FindInSortedData (stackSize, buyoutPrice)
	for j = 1,#self.sortedData do
		sd = self.sortedData[j];
		if (sd.stackSize == stackSize and sd.buyoutPrice == buyoutPrice and sd.yours) then
			return j;
		end
	end

	return 0;
end


-----------------------------------------

function AtrScan:FindMatchByStackSize (stackSize)

	local index = nil;

	local basedata = self.absoluteBest;

	if (self.bestPrices[stackSize]) then
		basedata = self.bestPrices[stackSize];
	end

	local numrows = #self.sortedData;

	for n = 1,numrows do

		local data = self.sortedData[n];

		if (basedata and data.itemPrice == basedata.itemPrice and data.stackSize == basedata.stackSize and data.yours == basedata.yours) then
			index = n;
			break;
		end
	end

	return index;

end

-----------------------------------------

function AtrScan:FindMatchByYours ()

	local index = nil;

	for j = 1,#self.sortedData do
		sd = self.sortedData[j];
		if (sd.yours) then
			index = j;
			break;
		end
	end

	return index;

end

-----------------------------------------

function AtrScan:FindCheapest ()

	local index = nil;

	for j = 1,#self.sortedData do
		sd = self.sortedData[j];
		if (sd.itemPrice > 0) then
			index = j;
			break;
		end
	end

	return index;

end


-----------------------------------------

function AtrScan:GetNumAvailable ()

	local num = 0;

	local data;
	for j = 1,#self.sortedData do

		data = self.sortedData[j];
		num = num + (data.count * data.stackSize);
	end

	return num;
end

-----------------------------------------

function AtrScan:IsNil ()

	if (self.itemName == nil or self.itemName == "" or self.itemName == "nil") then
		return true;
	end

	return false;
end

-----------------------------------------

ATR_FS_NULL			= 0;
ATR_FS_STARTED		= 1;
ATR_FS_ANALYZING	= 2;
ATR_FS_CLEANING_UP	= 3;

ATR_FSS_NULL		= 0;

gAtr_FullScanState		= ATR_FS_NULL;
gAtr_FullScanSubState	= ATR_FSS_NULL;

local gAtr_FullScanStart;
local gAtr_FullScanDur;
-- Track timeout state and reason for stopping early
gAtr_FullScanTimedOut = false;
gAtr_FullScanStopReason = nil;

-----------------------------------------

function Atr_GetDBsize()

	local n = 0;

	for _,_ in pairs (gAtr_ScanDB) do
		n = n + 1;
	end

	return n;
end


-----------------------------------------

local gNumAdded, gNumUpdated;

-----------------------------------------

-- Full scan, Ebonhold edition. One GetAll request, read the way Auctioneer reads it:
--  * wait until the server has finished sending: every auction has its item, or nothing new has come in for
--    3 s (no fixed time limit; sellers aren't waited for - some servers never send them);
--  * everyone else's "list updated" handlers are muted meanwhile (Blizzard's browse list and other addons
--    would redraw for each of the thousands of updates);
--  * the list is read a few milliseconds per frame, so the game never freezes;
--  * auctions whose item the game hasn't loaded yet are read again (3 passes, 2 s apart);
--  * a short answer from the server (fewer auctions than the auction house holds) is reported.
-- The lowest buyout per item name goes into the price list, as before; affixed items have their own names.

local FS = { budget = 8, settle = 3, nothingFor = 20, retryPasses = 3, retryDelay = 2 };

-- Our own GetAll timer: 10 minutes after the server last answered one. (The game's own flag assumes the
-- standard 15 minutes; Ebonhold answers sooner.) A request the server doesn't answer says its limit is longer:
-- that is reported, so we know.
local FS_COOLDOWN = 600;
function Atr_EB_FullScanWait ()
	local last = AUCTIONATOR_SAVEDVARS and AUCTIONATOR_SAVEDVARS.EB_LASTGETALL;
	if (not last) then return 0; end
	return math.max (0, last + FS_COOLDOWN - time ());
end
local fs;						-- the running scan
local fsMuted = {};

local function fsMute()
	fsMuted = { GetFramesRegisteredForEvent ("AUCTION_ITEM_LIST_UPDATE") };
	for _, f in ipairs (fsMuted) do f:UnregisterEvent ("AUCTION_ITEM_LIST_UPDATE"); end
end

local function fsUnmute()
	for _, f in ipairs (fsMuted) do f:RegisterEvent ("AUCTION_ITEM_LIST_UPDATE"); end
	fsMuted = {};
end

local function fsClock()
	return debugprofilestop and debugprofilestop() or (GetTime() * 1000);
end

function Atr_FullScanBusy()
	return fs ~= nil;
end

local fsDriver = CreateFrame ("Frame");
fsDriver:Hide();

local function fsStop (reason)
	fsDriver:Hide();
	fsUnmute();
	fs = nil;
	gAtr_FullScanState = ATR_FS_NULL;
	Atr_FullScanStatus:SetText (reason or "");
	Atr_FullScanStartButton:Enable();
	Atr_FullScanDone:Enable();
	if (Atr_Search_Button) then Atr_Search_Button:Enable(); end
	if (Atr_Adv_Search_Button) then Atr_Adv_Search_Button:Enable(); end
end

-- one auction: its name (from the item when the auction list hasn't got it yet) and its price per item
local function fsReadOne (x)
	local name, _, count, quality, _, _, _, _, buyoutPrice, _, _, owner = GetAuctionItemInfo ("list", x);
	if (not owner and not fs.ownerSeen[x]) then fs.ownerSeen[x] = true; fs.noOwner = fs.noOwner + 1; end
	if (not name) then
		local link = GetAuctionItemLink ("list", x);
		if (link) then
			local q;
			name, _, q = GetItemInfo (link);
			quality = quality or q;
		end
	end
	if (not name) then
		return false;
	end
	-- several item ids under one name (Torment versions; their prices are kept apart by id): counted
	local link = GetAuctionItemLink ("list", x);
	local id = link and tonumber (link:match ("item:(%d+)"));
	if (id) then
		local ids = fs.ids[name];
		if (not ids) then fs.ids[name] = id;
		elseif (ids ~= id and type (ids) ~= "table") then fs.ids[name] = { [ids] = true, [id] = true };
		elseif (type (ids) == "table") then ids[id] = true; end
	end
	if (buyoutPrice and buyoutPrice > 0) then
		local itemPrice = math.floor (buyoutPrice / math.max (1, count or 1));
		if (itemPrice > 0 and (fs.low[name] == nil or itemPrice < fs.low[name])) then
			fs.low[name] = itemPrice;
		end
		Atr_EB_NoteLow (fs.keyLow, fs.anyLow, link, itemPrice);
		fs.qual[name] = quality or fs.qual[name] or 1;
	end
	fs.read = fs.read + 1;
	return true;
end

local function fsStep()
	if (not AuctionFrame or not AuctionFrame:IsShown()) then
		fsStop ("Full scan stopped: the auction house was closed");
		return;
	end
	local t0 = fsClock();
	local now = GetTime();

	if (fs.phase == "wait") then
		local n, total = GetNumAuctionItems ("list");
		if (n == 0) then
			if (now - fs.sent > FS.nothingFor) then
				local last = AUCTIONATOR_SAVEDVARS and AUCTIONATOR_SAVEDVARS.EB_LASTGETALL;
				local ago = last and math.floor ((time () - last) / 60) or nil;
				AUCTIONATOR_SAVEDVARS = AUCTIONATOR_SAVEDVARS or {};
				AUCTIONATOR_SAVEDVARS.EB_REFUSED = { when = time (), minutesSinceLast = ago };
				local msg = ago and string.format ("Full scan refused by the server %d minutes after the last one: its limit is longer than our 10 minutes.", ago)
					or "Full scan: the server sent nothing (try again later).";
				zc.msg_atr (msg);
				fsStop (msg);
			end
			return;
		end
		if (fs.n == 0) then						-- the server answered: the 10 minutes start now
			AUCTIONATOR_SAVEDVARS = AUCTIONATOR_SAVEDVARS or {};
			AUCTIONATOR_SAVEDVARS.EB_LASTGETALL = time ();
		end
		if (fs.n ~= n) then						-- (more) auctions arrived: check them all
			fs.n, fs.total = n, total;
			fs.pending = {};
			for x = 1, n do fs.pending[x] = x; end
			fs.cursor = 1;
			fs.progress = now;
		end
		-- drop every auction whose item has arrived; a few ms per frame
		while (fs.cursor <= #fs.pending) do
			local x = fs.pending[fs.cursor];
			if (GetAuctionItemLink ("list", x)) then
				fs.pending[fs.cursor] = fs.pending[#fs.pending];
				fs.pending[#fs.pending] = nil;
				fs.progress = now;
			else
				fs.cursor = fs.cursor + 1;
			end
			if (fsClock() - t0 > FS.budget) then break; end
		end
		if (fs.cursor > #fs.pending) then
			-- nothing new for a few seconds (the count can grow in batches): the server is done
			if (now - fs.progress > FS.settle) then
				fs.waited = now - fs.sent;
				fs.phase, fs.i = "read", 1;
			else
				fs.cursor = 1;					-- some still on their way: look again
			end
		end
		Atr_FullScanStatus:SetText (string.format ("Receiving auctions (%d / %d)", fs.n - #fs.pending, fs.n));
		return;
	end

	if (fs.phase == "read") then
		while (fs.i <= fs.n) do
			if (not fsReadOne (fs.i)) then fs.missing[#fs.missing + 1] = fs.i; end
			fs.i = fs.i + 1;
			if (fsClock() - t0 > FS.budget) then break; end
		end
		Atr_FullScanStatus:SetText (string.format ("Processing (%d / %d)", fs.i - 1, fs.n));
		if (fs.i > fs.n) then
			fs.phase, fs.waitUntil = "retry", now + FS.retryDelay;
		end
		return;
	end

	if (fs.phase == "retry") then
		if (#fs.missing == 0 or fs.pass >= FS.retryPasses) then
			Atr_FullScanFinish();
			return;
		end
		if (now < fs.waitUntil) then
			Atr_FullScanStatus:SetText (string.format ("Waiting for %d items to load", #fs.missing));
			return;
		end
		fs.pass = fs.pass + 1;
		local still = {};
		for _, x in ipairs (fs.missing) do
			if (not fsReadOne (x)) then still[#still + 1] = x; end
		end
		fs.missing, fs.waitUntil = still, now + FS.retryDelay;
	end
end

fsDriver:SetScript ("OnUpdate", function () fsStep(); end);

function Atr_FullScanStart()

	local canQuery, canQueryAll = CanSendAuctionQuery();

	-- our 10 minute timer (not the game's 15 minute flag): a server that wants longer doesn't answer, and the
	-- scan says so after 20 s
	local wait = Atr_EB_FullScanWait ();
	if (wait > 0 and not fs) then
		local msg = string.format ("Full scan: next one in %d:%02d (10 minutes after the last).", math.floor (wait / 60), wait % 60);
		Atr_FullScanStatus:SetText (msg);
		zc.msg_atr (msg);
		return;
	end
	if (canQuery and not fs) then

		Atr_FullScanStatus:SetText (ZT("Scanning").."...");
		Atr_FullScanStartButton:Disable();
		Atr_FullScanDone:Disable();
		if (Atr_Search_Button) then Atr_Search_Button:Disable(); end
		if (Atr_Adv_Search_Button) then Atr_Adv_Search_Button:Disable(); end

		gAtr_FullScanStart = time();
		gAtr_FullScanDur   = nil;
		gAtr_FullScanTimedOut = false;
		gAtr_FullScanStopReason = nil;

		SortAuctionClearSort ("list");

		gNumAdded = 0;
		gNumUpdated = 0;

		fs = { phase = "wait", sent = GetTime(), n = 0, total = 0, pending = {}, cursor = 1, progress = GetTime(),
			   low = {}, qual = {}, missing = {}, read = 0, pass = 0, i = 1, ownerSeen = {}, noOwner = 0, ids = {}, keyLow = {}, anyLow = {},
			   forced = not canQueryAll };
		fsMute();
		QueryAuctionItems ("", nil, nil, 0, 0, 0, 0, 0, 0, true);
		gAtr_FullScanState = ATR_FS_STARTED;
		fsDriver:Show();
	end

end

-----------------------------------------

function Atr_CalcNewDBprice (_name, prices)

	if (prices[1] ~= BIGNUM) then
		return prices[1];
	end

	return 0;

end

-----------------------------------------

function Atr_AddToLowPrices (lowprices, itemPrice)

	if (itemPrice > 0) then
		if (itemPrice < lowprices[1]) then
			if (lowprices[1] < lowprices[2]) then
				lowprices[2] = lowprices[1];
			end
			lowprices[1] = itemPrice;
			return true;
		elseif (itemPrice < lowprices[2]) then
			lowprices[2] = itemPrice;
			return true;
		end
	end

	return false;
end




-----------------------------------------

local gScanDetails = {}

-----------------------------------------

function Atr_FullScanMoreDetails ()

	local minutes = math.floor (gAtr_FullScanDur/60);
	local seconds = gAtr_FullScanDur - (minutes * 60);

	zc.msg (" ");
	zc.msg_atr (string.format ("Scan complete (%d:%02d)", minutes, seconds));
	zc.msg_atr (ZT("Auctions scanned")..": |cffffffff", gScanDetails.numBatchAuctions, " |r("..gScanDetails.totalItems, "items)");
	zc.msg_atr ("|cffa335ee   "..ZT("Epic items")..": |r",		gScanDetails.numEachQual[5]);
	zc.msg_atr ("|cff0070dd   "..ZT("Rare items")..": |r",		gScanDetails.numEachQual[4]);
	zc.msg_atr ("|cff1eff00   "..ZT("Uncommon items")..": |r",	gScanDetails.numEachQual[3]);
	zc.msg_atr ("|cffffffff   "..ZT("Common items")..": |r",		gScanDetails.numEachQual[2]);
	zc.msg_atr ("|cff9d9d9d   "..ZT("Poor items")..": |r",		gScanDetails.numEachQual[1]);


	if (gScanDetails.numRemoved[4] > 0) then		zc.msg_atr (ZT("Rare items").." "..ZT("removed from database")..": |cffffffff",		gScanDetails.numRemoved[4]);		end
	if (gScanDetails.numRemoved[3] > 0) then		zc.msg_atr (ZT("Uncommon items").." "..ZT("removed from database")..": |cffffffff",	gScanDetails.numRemoved[3]);		end
	if (gScanDetails.numRemoved[2] > 0) then		zc.msg_atr (ZT("Common items").." "..ZT("removed from database")..": |cffffffff",	gScanDetails.numRemoved[2]);		end
	if (gScanDetails.numRemoved[1] > 0) then		zc.msg_atr (ZT("Poor items").." "..ZT("removed from database")..": |cffffffff",		gScanDetails.numRemoved[1]);		end

	zc.msg_atr (ZT("Items added to database")..": |cffffffff", gScanDetails.gNumAdded);
	zc.msg_atr (ZT("Items updated in database")..": |cffffffff", gScanDetails.gNumUpdated);
	zc.msg_atr (ZT("Items ignored")..": |cffffffff", gScanDetails.totalItems - (gScanDetails.gNumAdded + gScanDetails.gNumUpdated));
	zc.msg (" ");
end

-----------------------------------------

function Atr_FullScanFinish()

	gAtr_FullScanState = ATR_FS_ANALYZING;
	fsDriver:Hide();

	local numBatchAuctions, totalAuctions = fs.n, fs.total;
	local skipped = #fs.missing;

	local numEachQual = {0, 0, 0, 0, 0, 0, 0, 0, 0};
	local totalItems = 0;
	local numRemoved = { 0, 0, 0, 0, 0, 0, 0, 0 };

	for name, newprice in pairs (fs.low) do

		local qx = (fs.qual[name] or 1) + 1;

		numEachQual[qx]	= numEachQual[qx] + 1;
		totalItems		= totalItems + 1;

		if (qx < AUCTIONATOR_SCAN_MINLEVEL and gAtr_ScanDB[name]) then
			numRemoved[qx] = numRemoved[qx] + 1;
			gAtr_ScanDB[name] = nil;
		end

		if (qx >= AUCTIONATOR_SCAN_MINLEVEL) then
			if (gAtr_ScanDB[name] == nil) then
				gNumAdded = gNumAdded + 1;
			else
				gNumUpdated = gNumUpdated + 1;
			end
			gAtr_ScanDB[name] = newprice;
			if (gAtr_SeenDB) then gAtr_SeenDB[name] = time(); end
		end
	end

	-- prices not seen on the auction house for 14 days are dropped; younger old ones stay (their tooltip shows the age)
	local dropped, now = 0, time();
	if (gAtr_SeenDB and numBatchAuctions > 0) then
		for name in pairs (gAtr_ScanDB) do
			if (gAtr_SeenDB[name] == nil) then
				gAtr_SeenDB[name] = now - 86400;			-- from before this was kept: counted as a day old
			elseif (now - gAtr_SeenDB[name] > 14 * 86400) then
				gAtr_ScanDB[name], gAtr_SeenDB[name] = nil, nil;
				dropped = dropped + 1;
			end
		end
	end

	-- prices by id + affix; ones not seen for 14 days are dropped
	local idPrices = Atr_EB_StoreLow (fs.keyLow, fs.anyLow);
	if (gAtr_IdDB and numBatchAuctions > 0) then
		for key, e in pairs (gAtr_IdDB) do
			if (now - (e[2] or 0) > 14 * 86400) then gAtr_IdDB[key] = nil; end
		end
	end

	-- names with more than one item id (Torment versions under one name?)
	local multi, sample = 0, {};
	for name, ids in pairs (fs.ids) do
		if (type (ids) == "table") then
			multi = multi + 1;
			if (#sample < 10) then
				local list = {};
				for id in pairs (ids) do list[#list + 1] = id; end
				table.sort (list);
				sample[#sample + 1] = name.." ("..table.concat (list, ", ")..")";
			end
		end
	end

	gScanDetails.numBatchAuctions		= numBatchAuctions;
	gScanDetails.totalItems				= totalItems;
	gScanDetails.numEachQual			= numEachQual;
	gScanDetails.numRemoved				= numRemoved;
	gScanDetails.gNumAdded				= gNumAdded;
	gScanDetails.gNumUpdated			= gNumUpdated;

	gAtr_FullScanDur = time() - gAtr_FullScanStart;

	-- a short answer from the server, or items that never loaded: say so
	local notes = {};
	if (totalAuctions and numBatchAuctions < totalAuctions - 100) then
		notes[#notes + 1] = string.format ("the server sent %d of %d auctions", numBatchAuctions, totalAuctions);
	end
	if (skipped > 0) then
		notes[#notes + 1] = string.format ("%d auctions skipped (items not loaded)", skipped);
	end
	if (#notes > 0) then
		gAtr_FullScanTimedOut = true;
		gAtr_FullScanStopReason = "Incomplete: "..table.concat (notes, ", ");
	end

	-- this scan's numbers, kept for a look afterwards (/reload saves them)
	AUCTIONATOR_SAVEDVARS = AUCTIONATOR_SAVEDVARS or {};
	AUCTIONATOR_SAVEDVARS.EB_LASTSCAN = {
		when = time(), received = numBatchAuctions, total = totalAuctions, read = fs.read, skipped = skipped,
		noSeller = fs.noOwner, waited = math.floor ((fs.waited or 0) * 10 + 0.5) / 10,
		took = gAtr_FullScanDur, items = totalItems, added = gNumAdded, updated = gNumUpdated,
		retries = fs.pass, cooldownIgnored = fs.forced and true or false,
		dropped = dropped, namesWithSeveralIds = multi, severalIdsSample = sample, idPrices = idPrices,
	};
	zc.msg_atr (string.format ("received %d of %d auctions (server waited %.1fs), read %d, skipped %d, no seller %d%s",
		numBatchAuctions, totalAuctions or 0, fs.waited or 0, fs.read, skipped, fs.noOwner,
		fs.forced and " - sent during the GetAll cooldown" or ""));
	zc.msg_atr (string.format ("%d prices by item id + affix; %d old prices dropped (not seen for 14 days); %d names with more than one item id%s",
		idPrices, dropped, multi, multi > 0 and (" (e.g. "..sample[1]..")") or ""));

	fs = nil;
	fsUnmute();

	gAtr_FullScanState = ATR_FS_CLEANING_UP;

	Atr_FullScanMoreDetails();
	if (gAtr_FullScanStopReason) then zc.msg_atr (gAtr_FullScanStopReason); end

	Atr_FullScanStatus:SetText (gAtr_FullScanStopReason or "");
	Atr_FullScanStartButton:Enable();
	Atr_FullScanDone:Enable();

	Atr_FSR_scanned_count:SetText	(numBatchAuctions);
	Atr_FSR_added_count:SetText		(gNumAdded);
	Atr_FSR_updated_count:SetText	(gNumUpdated);
	Atr_FSR_ignored_count:SetText	(totalItems - (gNumAdded + gNumUpdated));

	Atr_FullScanHTML:Hide();
	Atr_FullScanResults:Show();

	Atr_FullScanResults:SetBackdropColor (0.3, 0.3, 0.4);

	AUCTIONATOR_LAST_SCAN_TIME = time();

	Atr_UpdateFullScanFrame ();

	if (Atr_Search_Button) then Atr_Search_Button:Enable(); end
	if (Atr_Adv_Search_Button) then Atr_Adv_Search_Button:Enable(); end

	if (Atr_IsTabSelected and (Atr_IsTabSelected(BUY_TAB) or (gCurrentPane == gShopPane))) then
		if (Atr_Shop_UpdateUI) then Atr_Shop_UpdateUI(); end
	end

	gAtr_FullScanNeedClear = true;	-- an empty search as soon as the server takes one: the big list leaves memory

	collectgarbage ("collect");
end

-----------------------------------------

function Atr_ShowFullScanFrame()

	Atr_FullScanHTML:Show();
	Atr_FullScanResults:Hide();

	Atr_FullScanFrame:Show();
	Atr_FullScanFrame:SetBackdropColor(0,0,0,100);

	Atr_UpdateFullScanFrame();
	Atr_FullScanStatus:SetText ("");

	local expText = "<html><body>"
					.."<p>"
					..ZT("Scanning is entirely optional.")
					.."<br/><br/>"
					..ZT("SCAN_EXPLANATION")
					.."</p>"
					.."</body></html>"
					;



	Atr_FullScanHTML:SetText (expText);
	Atr_FullScanHTML:SetSpacing (3);
end

-----------------------------------------

function Atr_UpdateFullScanFrame()

	Atr_FullScanDBsize:SetText (Atr_GetDBsize());

	if (AUCTIONATOR_LAST_SCAN_TIME) then
		Atr_FullScanDBwhen:SetText (date ("%A, %B %d at %I:%M %p", AUCTIONATOR_LAST_SCAN_TIME));
	else
		Atr_FullScanDBwhen:SetText (ZT("Never"));
	end

	local wait = Atr_EB_FullScanWait ();

	if (wait == 0) then
		if (not Atr_FullScanBusy()) then Atr_FullScanStartButton:Enable(); end
		Atr_FullScanNext:SetText(ZT("Now"));
	else
		-- the button stays on: pressing it early says how long is left (this window isn't refreshed while open)
		if (not Atr_FullScanBusy()) then Atr_FullScanStartButton:Enable(); end
		local when = math.floor (wait / 60);
		if (when == 0) then
			Atr_FullScanNext:SetText (ZT("in less than a minute"));
		elseif (when == 1) then
			Atr_FullScanNext:SetText (ZT("in about one minute"));
		else
			Atr_FullScanNext:SetText (string.format (ZT("in about %d minutes"), when));
		end
	end
end

-----------------------------------------

function Atr_FullScan_GetDurString()

	local minutes = math.floor (gAtr_FullScanDur/60);
	local seconds = gAtr_FullScanDur - (minutes * 60);

	return string.format ("%d:%02d", minutes, seconds);
end

-----------------------------------------

function Atr_FullScanFrameIdle()

    if (gAtr_FullScanState == ATR_FS_STARTED) then

        local btext = Atr_FullScanStatus:GetText ();

        if (btext and not fs) then
            gAtr_FullScanDur = time()- gAtr_FullScanStart;
            Atr_FullScanStatus:SetText (string.format ("Scanning (%s)", Atr_FullScan_GetDurString()));
        end

    end


    if (gAtr_FullScanState == ATR_FS_CLEANING_UP) then

        if (gAtr_FullScanNeedClear and CanSendAuctionQuery()) then
            gAtr_FullScanNeedClear = false;
            QueryAuctionItems ("xyzzy", 43, 43, 0, 7, 0);
        end
        if (not gAtr_FullScanStopReason) then Atr_FullScanStatus:SetText ("Cleaning up"); end

        if (GetNumAuctionItems("list") < 100) then
            if (gAtr_FullScanTimedOut and gAtr_FullScanStopReason) then
                Atr_FullScanStatus:SetText (gAtr_FullScanStopReason .. " — " .. string.format ("Scan complete (%s)", Atr_FullScan_GetDurString()));
            else
                Atr_FullScanStatus:SetText (string.format ("Scan complete (%s)", Atr_FullScan_GetDurString()));
            end
            PlaySound("AuctionWindowClose");
            gAtr_FullScanState = ATR_FS_NULL;
        end
    end

end