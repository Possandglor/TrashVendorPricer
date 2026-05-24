-- ============================================================================
-- 1. ИНИЦИАЛИЗАЦИЯ И НАСТРОЙКИ ПО УМОЛЧАНИЮ
-- ============================================================================
local ADDON_NAME = "TrashVendorPricer"
local defaults = {
    priceThreshold = 50,
    checkByStack = false,
    maxQuality = 0,
    blacklist = {},
    whitelist = {},
    -- Добавляем эти две строчки:
    minimapPos = 45, 
    showMinimapButton = true,
}

-- Глобальная переменная для сохранения настроек персонажа
TVP_Settings = {}

local qualities = {
    [0] = "|cff9d9d9dНизкое (Серые)|r",
    [1] = "|cfffffffffОбычное (Белые)|r",
    [2] = "|cff1eff00Необычное (Зеленые)|r",
}

-- Главный фрейм аддона
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("BAG_UPDATE")
frame:RegisterEvent("BAG_OPEN")

-- Переменные для безопасного таймера
local isWaiting = false
local timeSinceLastUpdate = 0
local DELAY_TIME = 0.2 -- задержка перед проверкой сумок в секундах

-- ============================================================================
-- 2. ЛОГИКА ОЧИСТКИ И ХРАНЕНИЯ ЛОГОВ
-- ============================================================================
-- Таблица, где будут храниться записи о выброшенных предметах в текущей сессии
TVP_PurgeLog = {}

local function IsInList(list, itemName)
    if not list or not itemName then return false end
    return list[string.lower(itemName)] or false
end

-- Функция для добавления записи в наш кастомный лог
local function AddToPurgeLog(name, count, singlePrice, totalPrice)
    table.insert(TVP_PurgeLog, 1, {
        name = name,
        count = count,
        singlePrice = singlePrice,
        totalPrice = totalPrice,
        time = date("%H:%M:%S")
    })
    
    -- Безопасно обновляем лог, только если фрейм и функция отрисовки уже проинициализированы
    if TVPMainFrame and TVPMainFrame.UpdateLogScroll then
        TVPMainFrame.UpdateLogScroll()
    end
end

local function CheckAndPurgeBags()
    for bag = 0, 4 do
        for slot = 1, GetContainerNumSlots(bag) do
            local itemID = GetContainerItemID(bag, slot)
            
            if itemID then
                local name, _, quality, _, _, _, _, _, _, _, itemSellPrice = GetItemInfo(itemID)
                
                if name and itemSellPrice and itemSellPrice > 0 then
                    local _, itemCount, locked = GetContainerItemInfo(bag, slot)
                    
                    if not locked then
                        local finalPrice = TVP_Settings.checkByStack and (itemSellPrice * itemCount) or itemSellPrice
                        local shouldDelete = false
                        
                        if IsInList(TVP_Settings.whitelist, name) then
                            shouldDelete = false
                        elseif IsInList(TVP_Settings.blacklist, name) then
                            shouldDelete = true
                        elseif quality <= TVP_Settings.maxQuality and finalPrice < TVP_Settings.priceThreshold then
                            shouldDelete = true
                        end
                        
                        if shouldDelete then
                            PickupContainerItem(bag, slot)
                            DeleteCursorItem()
                            
                            -- Вместо чата пишем в нашу менюшку
                            local total = itemSellPrice * itemCount
                            AddToPurgeLog(name, itemCount, itemSellPrice, total)
                        end
                    end
                end
            end
        end
    end
end
-- ============================================================================
-- 3. СОЗДАНИЕ САМОСТОЯТЕЛЬНОГО ИНТЕРФЕЙСА (GUI) С ЛОГОМ
-- ============================================================================
local MainFrame = CreateFrame("Frame", "TVPMainFrame", UIParent, "DialogBoxFrame")
MainFrame:SetSize(800, 420) -- Сделали окно шире под таблицу логов
MainFrame:SetPoint("CENTER", 0, 0)
MainFrame:SetMovable(true)
MainFrame:EnableMouse(true)
MainFrame:RegisterForDrag("LeftButton")
MainFrame:SetScript("OnDragStart", MainFrame.StartMoving)
MainFrame:SetScript("OnDragStop", MainFrame.StopMovingOrSizing)
MainFrame:Hide()

if _G[MainFrame:GetName().."Button"] then _G[MainFrame:GetName().."Button"]:Hide() end

local titleText = MainFrame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
titleText:SetPoint("TOP", MainFrame, "TOP", 0, -12)
titleText:SetText("Trash Vendor Pricer")

local closeBtn = CreateFrame("Button", nil, MainFrame, "UIPanelCloseButton")
closeBtn:SetPoint("TOPRIGHT", MainFrame, "TOPRIGHT", -5, -5)

tinsert(UISpecialFrames, "TVPMainFrame")

-- ЛЕВАЯ ПАНЕЛЬ: НАСТРОЙКИ
local optionsPanel = CreateFrame("Frame", nil, MainFrame)
optionsPanel:SetSize(380, 350)
optionsPanel:SetPoint("TOPLEFT", MainFrame, "TOPLEFT", 10, -40)

local activeEditBox = nil

local function CreateOptionsGUI()
    local priceEditBox = CreateFrame("EditBox", "TVPPriceEditBox", optionsPanel, "InputBoxTemplate")
    priceEditBox:SetSize(80, 20)
    priceEditBox:SetPoint("TOPLEFT", 20, -20)
    priceEditBox:SetNumeric(true)
    priceEditBox:SetAutoFocus(false)
    
    local priceLabel = optionsPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    priceLabel:SetPoint("LEFT", priceEditBox, "RIGHT", 10, 0)
    priceLabel:SetText("Порог цены в МЕДНЫХ монетах")

    local stackCheck = CreateFrame("CheckButton", "TVPStackCheck", optionsPanel, "InterfaceOptionsCheckButtonTemplate")
    stackCheck:SetPoint("TOPLEFT", 16, -50)
    _G[stackCheck:GetName() .. "Text"]:SetText("Проверять цену за весь СТАК")

    local qualityDropdown = CreateFrame("Frame", "TVPQualityDropdown", optionsPanel, "UIDropDownMenuTemplate")
    qualityDropdown:SetPoint("TOPLEFT", 0, -100)
    
    local dropdownLabel = optionsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    dropdownLabel:SetPoint("BOTTOMLEFT", qualityDropdown, "TOPLEFT", 16, 5)
    dropdownLabel:SetText("Удалять предметы качеством НЕ ВЫШЕ чем:")

    UIDropDownMenu_Initialize(qualityDropdown, function(self, level)
        for id, text in pairs(qualities) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = text
            info.value = id
            info.func = function(self)
                UIDropDownMenu_SetSelectedValue(qualityDropdown, self.value)
                TVP_Settings.maxQuality = self.value
            end
            UIDropDownMenu_AddButton(info)
        end
    end)

    local function CreateListEditBox(name, labelText, yOffset)
        local lbl = optionsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        lbl:SetPoint("TOPLEFT", 20, yOffset)
        lbl:SetText(labelText)

        local eb = CreateFrame("EditBox", name, optionsPanel, "InputBoxTemplate")
        eb:SetSize(340, 20)
        eb:SetPoint("TOPLEFT", 20, yOffset - 18)
        eb:SetAutoFocus(false)
        
        eb:SetScript("OnEditFocusGained", function(self) activeEditBox = self end)
        
        local hint = optionsPanel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        hint:SetPoint("TOPLEFT", eb, "BOTTOMLEFT", 0, -2)
        hint:SetText("Можно Шифт+Кликнуть по предмету из сумки")
        
        return eb
    end

    local blackListEB = CreateListEditBox("TVPBlacklistEB", "ЧЕРНЫЙ СПИСОК (выбрасывать всегда):", -160)
    local whiteListEB = CreateListEditBox("TVPWhitelistEB", "БЕЛЫЙ СПИСОК (никогда НЕ выбрасывать):", -220)

    -- ХУК НА ШИФТ+КЛИК
    local original_ContainerFrameItemButton_OnModifiedClick = ContainerFrameItemButton_OnModifiedClick
    ContainerFrameItemButton_OnModifiedClick = function(self, button, ...)
        if IsShiftKeyDown() and activeEditBox and activeEditBox:IsVisible() then
            local bag = self:GetParent():GetID()
            local slot = self:GetID()
            if bag and slot then
                local itemID = GetContainerItemID(bag, slot)
                if itemID then
                    local name = GetItemInfo(itemID)
                    if name then
                        local currentText = activeEditBox:GetText()
                        currentText = currentText:gsub("^%s*(.-)%s*$", "%1")
                        if currentText == "" then activeEditBox:SetText(name)
                        else activeEditBox:SetText(currentText .. ", " .. name) end
                        activeEditBox:SetFocus() 
                        return
                    end
                end
            end
        end
        return original_ContainerFrameItemButton_OnModifiedClick(self, button, ...)
    end

    local function ParseStringToTable(text)
        local t = {}
        if text then
            for name in string.gmatch(text, "([^,]+)") do
                name = string.gsub(name, "^%s*(.-)%s*$", "%1")
                if name ~= "" then t[string.lower(name)] = true end
            end
        end
        return t
    end

    local function ParseTableToString(t)
        if not t then return "" end
        local str = ""
        for name, _ in pairs(t) do
            local beautyName = name:gsub("^%l", string.upper)
            str = str .. beautyName .. ", "
        end
        return str:len() > 2 and str:sub(1, -3) or ""
    end

    local saveBtn = CreateFrame("Button", "TVPSaveButton", optionsPanel, "UIPanelButtonTemplate")
    saveBtn:SetSize(120, 30)
    saveBtn:SetPoint("BOTTOMLEFT", MainFrame, "BOTTOMLEFT", 20, 20)
    saveBtn:SetText("Сохранить")
    
    saveBtn:SetScript("OnClick", function()
        TVP_Settings.priceThreshold = tonumber(priceEditBox:GetText()) or defaults.priceThreshold
        TVP_Settings.checkByStack = (stackCheck:GetChecked() == 1 or stackCheck:GetChecked() == true) and true or false
        TVP_Settings.blacklist = ParseStringToTable(blackListEB:GetText())
        TVP_Settings.whitelist = ParseStringToTable(whiteListEB:GetText())
        
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00[TVP]:|r Настройки успешно сохранены!")
        MainFrame:Hide()
    end)

    MainFrame.RefreshValues = function()
        priceEditBox:SetText(tostring(TVP_Settings.priceThreshold or defaults.priceThreshold))
        stackCheck:SetChecked(TVP_Settings.checkByStack)
        UIDropDownMenu_SetSelectedValue(qualityDropdown, TVP_Settings.maxQuality or 0)
        UIDropDownMenu_SetText(qualityDropdown, qualities[TVP_Settings.maxQuality or 0])
        blackListEB:SetText(ParseTableToString(TVP_Settings.blacklist or {}))
        whiteListEB:SetText(ParseTableToString(TVP_Settings.whitelist or {}))
    end

    -- ============================================================================
    -- ПРАВАЯ ПАНЕЛЬ: ТАБЛИЦА ЛОГОВ (ScrollFrame) - ИСПРАВЛЕННАЯ ВЕРСТКА
    -- ============================================================================
    local logPanel = CreateFrame("Frame", "TVPLogPanel", MainFrame)
    logPanel:SetSize(380, 310)
    logPanel:SetPoint("TOPRIGHT", MainFrame, "TOPRIGHT", -25, -45)
    
    local bg = logPanel:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetTexture(0, 0, 0, 0.4)

    -- Функция для создания ровных заголовков
    local function CreateHeaderFS(text, xOffset, anchor)
        local fs = logPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        fs:SetPoint(anchor or "BOTTOMLEFT", logPanel, "TOPLEFT", xOffset, 5)
        fs:SetText(text)
        return fs
    end

    -- Ставим жесткие координаты для шапки таблицы
    CreateHeaderFS("Время", 10)
    CreateHeaderFS("Предмет", 70)
    CreateHeaderFS("Кол-во", 220)
    CreateHeaderFS("Цена", 270)
    CreateHeaderFS("Всего", 320)

    local scrollFrame = CreateFrame("ScrollFrame", "TVPLogScrollFrame", logPanel, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 5, -5)
    scrollFrame:SetPoint("BOTTOMRIGHT", -25, 5)

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(350, 1)
    scrollFrame:SetScrollChild(scrollChild)

    -- Создаем пулы строк. Теперь каждая строка состоит из 5 отдельных ровных колонок!
    local logRows = {}
    for i = 1, 100 do
        local rowFrame = CreateFrame("Frame", nil, scrollChild)
        rowFrame:SetSize(350, 20)
        rowFrame:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -((i-1) * 20))
        
        local function CreateRowFS(xOffset, color, justify)
            local fs = rowFrame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
            fs:SetPoint("LEFT", rowFrame, "LEFT", xOffset, 0)
            fs:SetSize(60, 20) -- ограничиваем ширину колонки
            if justify then fs:SetJustifyH(justify) else fs:SetJustifyH("LEFT") end
            if color then fs:SetTextColor(color[1], color[2], color[3]) end
            return fs
        end

        logRows[i] = {
            frame = rowFrame,
            time  = CreateRowFS(5, {0.5, 0.5, 0.5}),
            name  = CreateRowFS(65),
            count = CreateRowFS(215, nil, "LEFT"),
            price = CreateRowFS(265),
            total = CreateRowFS(315, {1, 0.1, 0.1})
        }
        -- Названию предмета даем больше ширины, чтобы не влезало на другие колонки
        logRows[i].name:SetSize(145, 20)
    end

    -- Функция перерисовки скролла
    MainFrame.UpdateLogScroll = function()
        for i = 1, 100 do
            local data = TVP_PurgeLog[i]
            if data then
                local displayName = data.name
                if displayName:len() > 28 then displayName = displayName:sub(1, 25) .. "..." end
                
                -- Заполняем каждую колонку отдельно без использования пробелов для подгонки
                logRows[i].time:SetText(data.time)
                logRows[i].name:SetText(displayName)
                logRows[i].count:SetText("x" .. data.count)
                logRows[i].price:SetText(data.singlePrice .. " м")
                logRows[i].total:SetText(data.totalPrice .. " м")
                
                logRows[i].frame:Show()
            else
                logRows[i].frame:Hide()
            end
        end
        scrollChild:SetSize(350, #TVP_PurgeLog * 20 + 1)
    end

    -- Кнопка Очистить Лог
    local clearLogBtn = CreateFrame("Button", nil, MainFrame, "UIPanelButtonTemplate")
    clearLogBtn:SetSize(120, 30)
    clearLogBtn:SetPoint("BOTTOMRIGHT", MainFrame, "BOTTOMRIGHT", -25, 20)
    clearLogBtn:SetText("Очистить лог")
    clearLogBtn:SetScript("OnClick", function()
        TVP_PurgeLog = {}
        MainFrame.UpdateLogScroll()
    end)
end

-- ============================================================================
-- 4. ОБРАБОТКА СОБЫТИЙ И ТАЙМЕР
-- ============================================================================
frame:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" and ... == ADDON_NAME then
        -- Инициализация настроек
        if type(TVP_Settings) ~= "table" then TVP_Settings = {} end
        for k, v in pairs(defaults) do
            if TVP_Settings[k] == nil then
                TVP_Settings[k] = v
            end
        end
        
        CreateOptionsGUI()
        TVPMainFrame:RefreshValues()
        self:UnregisterEvent("ADDON_LOADED")
        
    elseif event == "BAG_UPDATE" or event == "BAG_OPEN" then
        -- Запускаем безопасный таймер ожидания
        isWaiting = true
        timeSinceLastUpdate = 0
    end
end)

-- Безопасный OnUpdate обработчик для задержки
frame:SetScript("OnUpdate", function(self, elapsed)
    if isWaiting then
        timeSinceLastUpdate = timeSinceLastUpdate + elapsed
        if timeSinceLastUpdate >= DELAY_TIME then
            isWaiting = false
            CheckAndPurgeBags()
        end
    end
end)

-- ============================================================================
-- 5. РЕГИСТРАЦИЯ СЛЭШ-КОМАНДЫ (Глобально)
-- ============================================================================
local function ToggleTVPWindow()
    if TVPMainFrame:IsShown() then
        TVPMainFrame:Hide()
    else
        TVPMainFrame:RefreshValues()
        -- Если функция обновления лога уже создана, принудительно обновляем его при открытии
        if TVPMainFrame.UpdateLogScroll then
            TVPMainFrame.UpdateLogScroll()
        end
        TVPMainFrame:Show()
    end
end

SLASH_TVP1 = "/tvp"
SlashCmdList["TVP"] = ToggleTVPWindow
-- ============================================================================
-- 6. КНОПКА У МИНИКАРТЫ
-- ============================================================================
local miniButton = CreateFrame("Button", "TVPMinimapButton", Minimap)
miniButton:SetSize(32, 32)
miniButton:SetFrameStrata("MEDIUM")
miniButton:SetFrameLevel(8)
miniButton:SetToplevel(true)
miniButton:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

-- Текстура иконки (круглая под стиль миникарты, используем стандартную монетку)
local icon = miniButton:CreateTexture(nil, "BACKGROUND")
icon:SetSize(20, 20)
icon:SetPoint("CENTER", 0, 0)
icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")

-- Ободок кнопки
local border = miniButton:CreateTexture(nil, "OVERLAY")
border:SetSize(52, 52)
border:SetPoint("TOPLEFT", 0, 0)
border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

-- Функция обновления позиции на круге миникарты
local function UpdateButtonPosition()
    local angle = TVP_Settings.minimapPos or 45
    -- Расчет координат по окружности миникарты
    local x = math.cos(math.rad(angle)) * 80
    local y = math.sin(math.rad(angle)) * 80
    miniButton:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

-- Перетаскивание кнопки мышкой строго по окружности миникарты
miniButton:RegisterForDrag("LeftButton")
miniButton:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function(self)
        -- Получаем координаты центра миникарты
        local mx, my = Minimap:GetCenter()
        -- Получаем текущие координаты курсора
        local cx, cy = GetCursorPosition()
        local scale = Minimap:GetEffectiveScale()
        
        -- Считаем смещение курсора относительно центра карты
        local x = (cx / scale) - mx
        local y = (cy / scale) - my
        
        -- Высчитываем правильный угол в градусах
        local angle = math.deg(math.atan2(y, x))
        if angle < 0 then angle = angle + 360 end
        
        TVP_Settings.minimapPos = angle
        UpdateButtonPosition()
    end)
end)

miniButton:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
end)

-- Клик по кнопке открывает наше кастомное окно
miniButton:SetScript("OnClick", function(self, button)
    if button == "LeftButton" then
        ToggleTVPWindow()
    end
end)

-- Тултип при наведении
miniButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("|cff00ff00Trash Vendor Pricer|r")
    GameTooltip:AddLine("ЛКМ: Открыть настройки", 1, 1, 1)
    GameTooltip:AddLine("Зажми ЛКМ: Перетащить кнопку", 0.5, 0.5, 0.5)
    GameTooltip:Show()
end)
miniButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- Инициализируем позицию при старте (вызовется чуть позже загрузки настроек)
local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("PLAYER_LOGIN")
initFrame:SetScript("OnEvent", function()
    UpdateButtonPosition()
    if TVP_Settings.showMinimapButton == false then
        miniButton:Hide()
    end
end)