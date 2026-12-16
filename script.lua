local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

-- === CONFIGURATION ===
local SAFE_DENSITY = 100
local PART_SIZE = 3

-- Состояния
local isMassEnabled = true
local glitchPart = nil
local glitchWeld = nil
local root = nil

-- Переменные для слежения за позицией предмета во время эмоций
local lastToolPosition = nil
local lastToolMass = 0

-- Таблица для очистки старых ивентов после смерти
local activeConnections = {}

-- === Вспомогательная функция для подсчета массы предмета ===
local function getToolMass(tool)
    local totalMass = 0
    for _, part in ipairs(tool:GetDescendants()) do
        if part:IsA("BasePart") and not part.Massless then
            totalMass = totalMass + part:GetMass()
        end
    end
    return totalMass
end

-- === НОВАЯ ФУНКЦИЯ: Анализ строения тела и "сломанности" аватара ===
local function getBodySkew(character, rootPart)
    local weightedCenter = Vector3.new(0, 0, 0)
    local totalBodyMass = 0
    
    for _, part in ipairs(character:GetChildren()) do
        -- Сканируем только части тела игрока (игнорируем RootPart, инструменты и наш глитч-парт)
        if part:IsA("BasePart") and part ~= rootPart and part.Name ~= "GlitchMass_Safe" then
            local partMass = part:GetMass()
            weightedCenter = weightedCenter + (part.Position * partMass)
            totalBodyMass = totalBodyMass + partMass
        end
    end
    
    if totalBodyMass > 0 then
        -- Реальный центр тяжести всех конечностей и головы аватара
        local realCenterOfMass = weightedCenter / totalBodyMass
        -- Вектор перекоса: насколько сильно "сломан" скин относительно центра (HumanoidRootPart)
        return realCenterOfMass - rootPart.Position
    end
    
    return Vector3.new(0, 0, 0)
end

-- === 3. ФИЗИКА СДВИГА МАССЫ ===
local function getTorso(character)
    return character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
end

local function removeGlitch()
    if glitchPart then
        glitchPart:Destroy()
        glitchPart = nil
    end
    if glitchWeld then
        glitchWeld:Destroy()
        glitchWeld = nil
    end
end

local function applyGlitch(character, useLastPos)
    local success, err = pcall(function()
        if not isMassEnabled then return end
        root = character:FindFirstChild("HumanoidRootPart")
        local torso = getTorso(character)
        if not root or not torso then return end
        
        removeGlitch()
        
        -- 1. Вычисляем перекос строения тела (если скин сломанный — этот вектор будет большим)
        local bodySkewVector = getBodySkew(character, root)
        -- Степень "сломанности" аватара в числах (чем кривее/асимметричнее скин, тем выше множитель)
        local brokenBodyMultiplier = 1 + (bodySkewVector.Magnitude * 1.5)
        
        -- Базовая позиция теперь учитывает перекос самого тела
        local targetCFrame = torso.CFrame + (bodySkewVector * 0.5)
        local currentTool = character:FindFirstChildWhichIsA("Tool")
        
        if currentTool then
            -- Сценарий 1: Предмет прямо сейчас в руке
            local toolHandle = currentTool:FindFirstChild("Handle") or currentTool:FindFirstChildWhichIsA("BasePart")
            if toolHandle then
                local toolMass = getToolMass(currentTool)
                
                lastToolPosition = toolHandle.Position
                lastToolMass = toolMass
                
                local offsetVector = toolHandle.Position - torso.Position
                local armExtension = offsetVector.Magnitude
                
                if armExtension > 0 then
                    local direction = offsetVector.Unit
                    local baseDistance = toolMass * 0.01
                    
                    -- Умножаем рычаг руки на коэффициент "сломанности" тела
                    local finalDistance = (baseDistance * armExtension) * brokenBodyMultiplier
                    
                    if finalDistance > 0 then
                        targetCFrame = targetCFrame + (direction * finalDistance)
                    end
                end
            end
        elseif useLastPos and lastToolPosition then
            -- Сценарий 2: Предмет только что убрали во время эмоции
            local offsetVector = lastToolPosition - torso.Position
            local armExtension = offsetVector.Magnitude
            
            if armExtension > 0 then
                local direction = offsetVector.Unit
                local baseDistance = lastToolMass > 0 and (lastToolMass * 0.01) or 0.15
                
                -- В момент убирания учитываем и вылет руки, и перекос сломанного тела
                local finalDistance = (baseDistance * armExtension) * brokenBodyMultiplier
                targetCFrame = targetCFrame + (direction * finalDistance)
            end
        end
        
        glitchPart = Instance.new("Part")
        glitchPart.Name = "GlitchMass_Safe"
        glitchPart.Size = Vector3.new(PART_SIZE, PART_SIZE, PART_SIZE)
        glitchPart.Transparency = 1
        glitchPart.CanCollide = false
        glitchPart.Massless = false
        glitchPart.CustomPhysicalProperties = PhysicalProperties.new(SAFE_DENSITY, 0, 0, 0, 0)
        glitchPart.CFrame = targetCFrame
        glitchPart.Parent = character
        
        glitchWeld = Instance.new("Weld")
        glitchWeld.Part0 = root
        glitchWeld.Part1 = glitchPart
        glitchWeld.C0 = root.CFrame:ToObjectSpace(glitchPart.CFrame)
        glitchWeld.Parent = glitchPart
    end)
end

-- === 4. КЛИКИ И ИНВЕНТАРЬ ===
local function setupCharacter(character)
    for _, conn in ipairs(activeConnections) do
        if conn then conn:Disconnect() end
    end
    activeConnections = {}
    
    removeGlitch()
    lastToolPosition = nil
    lastToolMass = 0
    
    root = character:WaitForChild("HumanoidRootPart", 5)
    if not root then return end
    
    local trackConn = RunService.Heartbeat:Connect(function()
        local currentTool = character:FindFirstChildWhichIsA("Tool")
        if currentTool then
            local toolHandle = currentTool:FindFirstChild("Handle") or currentTool:FindFirstChildWhichIsA("BasePart")
            if toolHandle then
                lastToolPosition = toolHandle.Position
                lastToolMass = getToolMass(currentTool)
            end
        end
    end)
    table.insert(activeConnections, trackConn)
    
    task.defer(function()
        applyGlitch(character, false)
    end)

    local childAddedConn = character.ChildAdded:Connect(function(child)
        if child:IsA("Tool") then
            task.defer(function()
                applyGlitch(character, false)
            end)
        end
    end)
    table.insert(activeConnections, childAddedConn)
    
    local childRemovedConn = character.ChildRemoved:Connect(function(child)
        if child:IsA("Tool") then
            applyGlitch(character, true)
        end
    end)
    table.insert(activeConnections, childRemovedConn)
end

player.CharacterAdded:Connect(setupCharacter)
if player.Character then
    setupCharacter(player.Character)
end
