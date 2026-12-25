-- SEYHANHUB AA HELPER (mobile Delta): Auto Buy + Anti-Ragdoll + FPS Boost
if _G.__SeyhanAAStop then pcall(_G.__SeyhanAAStop) end
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local localPlayer = Players.LocalPlayer
local PlayerGui = localPlayer:WaitForChild("PlayerGui")
local HUB = {}

local function createAdminHelper(player, runService, saved, changed, deps)
    saved = saved or {}
    deps = deps or {}
    local promptService = game:GetService("ProximityPromptService")
    local h = {
        alive = true, autoBuy = saved.autoBuy == true, antiRagdoll = saved.antiRagdoll == true,
        lockPosition = saved.lockPosition == true, worker = nil, heartbeat = nil,
        characterConnection = nil, humanoidConnection = nil, lockedCFrame = nil,
        status = "Admin Abuse Helper Off",
    }
    local connections, characterConnections, antiConnections = {}, {}, {}
    local visiblePrompts, visibleCount = {}, 0
    local character, humanoid, root, antiRecord, lockRecord
    local activePrompt, elapsed = nil, 0
    local updateHeartbeat, attemptPurchase
    local controls, camera = deps.controls, deps.camera
    local function serverAuthority()
        if type(deps.serverAuthority) ~= "function" then return false end
        local ok, value = pcall(deps.serverAuthority)
        return ok and value == true
    end
    local function ragdollActive()
        local ok, value = pcall(function() return player:GetAttribute("RagdollEndTime") end)
        local clockOk, now = pcall(function() return workspace:GetServerTimeNow() end)
        return ok and clockOk and type(value) == "number" and value > now
    end
    local skeletalJoints = {Root = true, RootJoint = true, Waist = true, Neck = true,
        LeftShoulder = true, RightShoulder = true, LeftElbow = true, RightElbow = true,
        LeftWrist = true, RightWrist = true, LeftHip = true, RightHip = true,
        LeftKnee = true, RightKnee = true, LeftAnkle = true, RightAnkle = true}
    local protectedStates = {
        Enum.HumanoidStateType.Ragdoll, Enum.HumanoidStateType.FallingDown,
        Enum.HumanoidStateType.Physics, Enum.HumanoidStateType.PlatformStanding,
    }
    local function emit(message)
        if message then h.status = message end
        if changed then pcall(changed, h) end
    end
    local function disconnect(list)
        for _, connection in ipairs(list) do pcall(connection.Disconnect, connection) end
        table.clear(list)
    end
    local function connect(list, signal, callback)
        local connection = signal:Connect(callback)
        list[#list + 1] = connection
        return connection
    end
    local function cancelPurchase()
        local worker = h.worker
        h.worker, activePrompt = nil, nil
        if worker then pcall(task.cancel, worker) end
    end
    local function isBadState(state)
        for _, protected in ipairs(protectedStates) do
            if protected == state then return true end
        end
        return false
    end
    local function restoreAntiRagdoll()
        disconnect(antiConnections)
        h.humanoidConnection = nil
        local record = antiRecord
        antiRecord = nil
        if not record then return end
        for object, values in pairs(record.rig or {}) do
            pcall(function()
                if object.Enabled == values.applied then
                    local restored = values.applied
                    if ragdollActive() then restored = values.original end
                    object.Enabled = restored
                end
            end)
        end
        if controls and record.controlsChanged and not h.lockPosition then
            pcall(function() if controls.controlsEnabled == true and record.controlsEnabled == false and ragdollActive() then controls:Disable() end end)
        end
        if camera and record.cameraChanged and ragdollActive() then
            pcall(function() if camera.CameraSubject == record.humanoid then camera.CameraSubject = record.cameraSubject end end)
        end
        for state, enabled in pairs(record.states) do
            pcall(function()
                -- Restore only our applied false value; preserve game changes made
                -- while the toggle was active.
                if record.humanoid:GetStateEnabled(state) == false then
                    record.humanoid:SetStateEnabled(state, enabled)
                end
            end)
        end
        if record.platformChanged then
            pcall(function()
                if record.humanoid.PlatformStand == false then
                    record.humanoid.PlatformStand = record.platformStand and ragdollActive()
                end
            end)
        end
    end
    local function applyAntiRagdoll()
        restoreAntiRagdoll()
        if not h.alive or not h.antiRagdoll or not humanoid then return end
        local current = humanoid
        local clock = deps.now or os.clock
        local record = {humanoid = current, states = {}, platformStand = current.PlatformStand,
            platformChanged = false, rig = {}, controlsEnabled = controls and controls.controlsEnabled,
            cameraSubject = camera and camera.CameraSubject}
        antiRecord = record
        if not serverAuthority() then
            for _, state in ipairs(protectedStates) do
                local ok, enabled = pcall(current.GetStateEnabled, current, state)
                if ok then
                    record.states[state] = enabled
                    pcall(current.SetStateEnabled, current, state, false)
                end
            end
        end
        local writing, lastRecovery = false, -math.huge
        local impactUntil, ragdollUntil = 0, 0
        local safeVelocity, safeTime, safeRoot = Vector3.zero, clock(), nil
        local upwardSpeed, upwardTime, airborne = 0, clock(), false
        local jumpGeneration, safeJumpGeneration, jumpQueued = 0, 0, false
        local recover
        local function hitRoot()
            if not character or player.Character ~= character or current ~= humanoid or current.Health <= 0
                or not character:IsDescendantOf(workspace) then return nil end
            local part = root and root.Parent == character and root or character:FindFirstChild("HumanoidRootPart")
            if not part or not part:IsA("BasePart") or not part:IsDescendantOf(character) then return nil end
            return part
        end
        local function locallyControlled(part)
            return not serverAuthority() and not part.Anchored and not part:GetAttribute("NetworkOwnerSet")
        end
        local function jumpSpeed()
            if current.UseJumpPower then return math.max(0, current.JumpPower) end
            return math.sqrt(2 * math.max(0, workspace.Gravity) * math.max(0, current.JumpHeight))
        end
        local function startJump(fromState)
            if h.lockPosition or current.Health <= 0 then return end
            local now = clock()
            if fromState and jumpQueued and now - upwardTime <= 0.25 then
                jumpQueued = false
                return -- The state transition belongs to the already recorded input.
            end
            if not fromState and (current.FloorMaterial == Enum.Material.Air
                or current:GetState() == Enum.HumanoidStateType.Jumping) then return end
            upwardSpeed, upwardTime, airborne = jumpSpeed(), clock(), true
            jumpGeneration += 1
            jumpQueued = not fromState
        end
        local function markImpact()
            if writing or not h.alive or not h.antiRagdoll or current ~= humanoid or current.Health <= 0 then return end
            local now = clock()
            if now >= impactUntil and now >= ragdollUntil then
                -- Use the last clean sample, not velocity already contaminated by a hit.
                local part = hitRoot()
                local clean = part and part == safeRoot and now - safeTime <= 0.25
                local pendingJump = jumpQueued and now - upwardTime <= 0.25
                if not pendingJump and (not clean or jumpGeneration <= safeJumpGeneration) then
                    upwardSpeed = clean and math.max(0, safeVelocity.Y - math.max(0, workspace.Gravity) * (now - safeTime)) or 0
                    upwardTime = now
                    airborne = current.FloorMaterial == Enum.Material.Air
                    if current.Jump then startJump()
                    elseif not clean and current:GetState() == Enum.HumanoidStateType.Jumping then startJump(true) end
                end
            end
            -- CombatController can delay its impulse for up to one second.
            impactUntil = math.max(impactUntil, now + 1.1)
        end
        local function refreshRagdollWindow()
            local ok, endTime = pcall(function() return player:GetAttribute("RagdollEndTime") end)
            local clockOk, serverNow = pcall(function() return workspace:GetServerTimeNow() end)
            if ok and clockOk and type(endTime) == "number" and endTime > serverNow then
                markImpact()
                ragdollUntil = clock() + endTime - serverNow
            else ragdollUntil = 0 end
        end
        local function correctMotion(sample)
            if not h.alive or not h.antiRagdoll then return end
            local part = hitRoot()
            if not part then return end
            local now = clock()
            if now >= impactUntil and now >= ragdollUntil then
                if sample ~= false then
                    safeVelocity, safeTime, safeRoot = part.AssemblyLinearVelocity, now, part
                    safeJumpGeneration = jumpGeneration
                end
                return
            end
            if not locallyControlled(part) then return end
            if recover then recover() end
            local velocity = part.AssemblyLinearVelocity
            local walkSpeed = math.max(0, current.WalkSpeed)
            local planarSpeed = math.sqrt(velocity.X * velocity.X + velocity.Z * velocity.Z)
            local cleanSpeed = safeRoot == part and math.sqrt(safeVelocity.X * safeVelocity.X + safeVelocity.Z * safeVelocity.Z) or 0
            local planarLimit = math.max(walkSpeed, math.min(cleanSpeed, walkSpeed * 1.5))
            -- Allow normal walking/sprinting. Large hit impulses follow the player's input.
            local x, y, z = velocity.X, velocity.Y, velocity.Z
            if walkSpeed > 1 and planarSpeed > planarLimit + 1 then
                local direction = current.MoveDirection
                local magnitude = math.sqrt(direction.X * direction.X + direction.Z * direction.Z)
                local scale = magnitude > 1 and 1 / magnitude or 1
                if h.lockPosition then scale = 0 end
                x, z = direction.X * scale * walkSpeed, direction.Z * scale * walkSpeed
            end
            local grounded = current.FloorMaterial ~= Enum.Material.Air
            if not grounded then airborne = true end
            if grounded and airborne and velocity.Y <= 0 and current:GetState() ~= Enum.HumanoidStateType.Jumping
                and not (jumpQueued and now - upwardTime <= 0.25) then
                upwardSpeed, upwardTime, airborne = 0, now, false
            end
            local ceiling = math.max(0, upwardSpeed - math.max(0, workspace.Gravity) * (now - upwardTime))
            if y > ceiling then y = ceiling end
            -- Leave downward velocity alone: stopping a fall here would suspend the avatar.
            if x ~= velocity.X or y ~= velocity.Y or z ~= velocity.Z then
                part.AssemblyLinearVelocity = Vector3.new(x, y, z)
            end
            if part.AssemblyAngularVelocity.Magnitude > 0.01 then part.AssemblyAngularVelocity = Vector3.zero end
        end
        local function watchJoint(object)
            if record.rig[object] or serverAuthority() then return end
            local constraint = object:IsA("BallSocketConstraint")
            if not (constraint or object:IsA("AnimationConstraint") or object:IsA("Motor6D")) then return end
            local name = constraint and object.Name:gsub("BallSocket$", "") or object.Name
            if not skeletalJoints[name] then return end
            local values = {original = object.Enabled, applied = not constraint, writing = false}
            record.rig[object] = values
            local function keepJoint()
                if values.writing or not h.alive or not h.antiRagdoll or current ~= humanoid
                    or current.Health <= 0 or serverAuthority() then return end
                if object.Enabled == values.applied then return end
                markImpact()
                values.original = object.Enabled values.writing = true
                pcall(function() object.Enabled = values.applied end)
                values.writing = false
            end
            connect(antiConnections, object:GetPropertyChangedSignal("Enabled"), keepJoint)
            keepJoint()
        end
        recover = function(state)
            if writing or not h.alive or not h.antiRagdoll or current ~= humanoid or current.Health <= 0 then return end
            if clock() >= impactUntil and clock() >= ragdollUntil and not isBadState(state or current:GetState()) then return end
            writing = true
            pcall(function()
                if not serverAuthority() and current.PlatformStand then
                    record.platformStand, record.platformChanged = true, true
                    current.PlatformStand = false
                end
                if controls and not h.lockPosition and controls.controlsEnabled == false then
                    record.controlsEnabled, record.controlsChanged = false, true
                    controls:Enable()
                end
                if camera and camera.CameraSubject ~= current and camera.CameraSubject and character
                    and camera.CameraSubject:IsDescendantOf(character) then
                    record.cameraSubject, record.cameraChanged = camera.CameraSubject, true
                    camera.CameraSubject = current
                end
                if not serverAuthority() and isBadState(state or current:GetState()) and clock() - lastRecovery > 0.1 then
                    lastRecovery = clock()
                    -- GettingUp can add a stand-up kick while the rig is still being restored.
                    local nextState = current.FloorMaterial == Enum.Material.Air
                        and Enum.HumanoidStateType.Freefall or Enum.HumanoidStateType.Running
                    current:ChangeState(nextState)
                end
            end)
            writing = false
        end
        refreshRagdollWindow()
        pcall(function()
            for _, object in ipairs(character:QueryDescendants("AnimationConstraint, Motor6D, BallSocketConstraint")) do watchJoint(object) end
            connect(antiConnections, character.DescendantAdded, watchJoint)
        end)
        h.humanoidConnection = connect(antiConnections, current.StateChanged, function(previous, state)
            if writing then return end
            if state == Enum.HumanoidStateType.Jumping and previous ~= state then
                startJump(true)
            elseif isBadState(state) then
                markImpact()
                recover(state)
            end
        end)
        connect(antiConnections, current:GetPropertyChangedSignal("Jump"), function()
            if current.Jump then startJump() end
        end)
        connect(antiConnections, current:GetPropertyChangedSignal("PlatformStand"), function()
            if not writing and current.PlatformStand then markImpact() recover() end
        end)
        connect(antiConnections, current.Died, function()
            if antiRecord == record then restoreAntiRagdoll() end
        end)
        pcall(function()
            connect(antiConnections, player:GetAttributeChangedSignal("RagdollEndTime"), function()
                refreshRagdollWindow()
                task.defer(function() if antiRecord == record then recover() end end)
            end)
        end)
        if deps.impactSignal then
            connect(antiConnections, deps.impactSignal, function() markImpact() end)
        end
        if camera then connect(antiConnections, camera:GetPropertyChangedSignal("CameraSubject"), function() recover() end) end
        -- Remove impulses both before integration and after collision responses.
        if runService.PreSimulation then connect(antiConnections, runService.PreSimulation, function() correctMotion(false) end) end
        connect(antiConnections, runService.PostSimulation or runService.Heartbeat, correctMotion)
        recover()
    end

    local function releasePosition()
        local record = lockRecord
        lockRecord, h.lockedCFrame = nil, nil
        if not record then return end
        if controls and record.controlsEnabled == true then
            pcall(function() if controls.controlsEnabled == false and (h.antiRagdoll or not ragdollActive()) then controls:Enable() end end)
        end
    end
    local function capturePosition()
        releasePosition()
        if not h.alive or not h.lockPosition or not root then return end
        local ok, record = pcall(function()
            return {root = root, cframe = root.CFrame, humanoid = humanoid,
                controlsEnabled = controls and controls.controlsEnabled}
        end)
        if not ok then return end
        lockRecord, h.lockedCFrame = record, record.cframe
        pcall(function()
            if controls then controls:Disable() end
            if humanoid then
                humanoid.Jump = false humanoid:Move(Vector3.zero, false)
            end
        end)
    end
    local function currentRoot()
        if not root or not character or player.Character ~= character then return nil end
        if not root:IsDescendantOf(character) or not character:IsDescendantOf(workspace) then return nil end
        if not humanoid or humanoid.Health <= 0 then return nil end
        return root
    end
    local function brainrotPurchase(prompt)
        if not prompt:IsA("ProximityPrompt") or not prompt:IsDescendantOf(workspace)
            or not prompt:HasTag("AnimalPurchasePrompt") then return false end
        if tostring(prompt.ActionText):lower():match("^%s*(.-)%s*$") ~= "purchase" then return false end
        local model = prompt:FindFirstAncestorOfClass("Model")
        local uid = prompt:GetAttribute("UID")
        return model ~= nil and model:HasTag("Animal") and type(uid) == "string" and uid ~= ""
            and uid == model.Name and type(model:GetAttribute("Index")) == "string"
    end
    local function promptPosition(prompt)
        local parent = prompt.Parent
        if not parent then return nil end
        if parent:IsA("Attachment") then return parent.WorldPosition end
        if parent:IsA("BasePart") then return parent.Position end
        if parent:IsA("Model") then return parent:GetPivot().Position end
        return nil
    end
    local function nearbyVisible(prompt, record)
        if not h.alive or not h.autoBuy or visiblePrompts[prompt] ~= record
            or record.attempted then return nil end
        local current = currentRoot()
        if not current or not brainrotPurchase(prompt) or not prompt.Enabled
            or prompt:GetAttribute("Disabled") == true
            or prompt:GetAttribute("TargetPlayer") == player.UserId then return nil end
        local position = promptPosition(prompt)
        if not position or prompt.MaxActivationDistance <= 0 then return nil end
        local distance = (current.Position - position).Magnitude
        if distance > prompt.MaxActivationDistance then return nil end
        return distance
    end
    local function removePrompt(prompt)
        if visiblePrompts[prompt] then
            visiblePrompts[prompt] = nil
            visibleCount -= 1
        end
        if activePrompt == prompt then cancelPurchase() end
        updateHeartbeat()
    end
    local function cleanupTracked()
        local changedSet = false
        for prompt in pairs(visiblePrompts) do
            local ok, alive = pcall(function()
                return prompt:IsDescendantOf(workspace) and prompt.Enabled
            end)
            if not ok or not alive then
                visiblePrompts[prompt] = nil
                visibleCount -= 1
                changedSet = true
                if activePrompt == prompt then cancelPurchase() end
            end
        end
        return changedSet
    end
    attemptPurchase = function()
        if h.worker or not h.alive or not h.autoBuy or type(fireproximityprompt) ~= "function" then return end
        local nearest, record, best = nil, nil, math.huge
        for prompt, entry in pairs(visiblePrompts) do
            local ok, distance = pcall(nearbyVisible, prompt, entry)
            if ok and distance and distance < best then nearest, record, best = prompt, entry, distance end
        end
        if not nearest then return end
        local job
        job = task.defer(function()
            if h.worker ~= job then return end
            local ok, distance = pcall(nearbyVisible, nearest, record)
            if ok and distance then
                record.attempted = true
                emit("Purchasing Nearby Brainrot...")
                -- Activate once, after visibility and distance are revalidated.
                -- The executor prompt helper completes activation immediately.
                pcall(fireproximityprompt, nearest)
            end
            if h.worker == job then
                h.worker, activePrompt = nil, nil
                if h.alive and h.autoBuy then emit("Auto Buy Active") end
            end
        end)
        h.worker, activePrompt = job, nearest
    end
    updateHeartbeat = function()
        local needed = h.alive and (h.lockPosition or (h.autoBuy and visibleCount > 0))
        if not needed then
            if h.heartbeat then h.heartbeat:Disconnect() h.heartbeat = nil end
            return
        end
        if h.heartbeat then return end
        h.heartbeat = runService.Heartbeat:Connect(function(dt)
            if not h.alive then return end
            cleanupTracked()
            if h.lockPosition and lockRecord and currentRoot() == lockRecord.root then
                pcall(function()
                    if controls and controls.controlsEnabled then controls:Disable() end
                    if humanoid then humanoid.Jump = false humanoid:Move(Vector3.zero, false) end
                end)
            end
            if h.autoBuy and visibleCount > 0 then
                elapsed += dt
                if elapsed >= 0.1 then elapsed = 0 attemptPurchase() end
            end
            if visibleCount == 0 and not h.lockPosition then updateHeartbeat() end
        end)
    end
    local function refreshCharacterParts()
        if not h.alive or not character or player.Character ~= character then return end
        local nextHumanoid = character:FindFirstChildOfClass("Humanoid")
        local nextRoot = character:FindFirstChild("HumanoidRootPart")
        if nextRoot and not nextRoot:IsA("BasePart") then nextRoot = nil end
        local humanoidChanged = nextHumanoid ~= humanoid
        if humanoidChanged then
            restoreAntiRagdoll()
            humanoid = nextHumanoid
            applyAntiRagdoll()
            if humanoid then
                pcall(function() connect(characterConnections, humanoid.Died, function() releasePosition() end) end)
            end
        end
        if nextRoot ~= root then
            releasePosition()
            root = nextRoot
            capturePosition()
        elseif humanoidChanged and h.lockPosition then
            capturePosition()
        end
        updateHeartbeat()
    end
    local function bindCharacter(nextCharacter)
        cancelPurchase()
        disconnect(characterConnections)
        restoreAntiRagdoll()
        releasePosition()
        character, humanoid, root = nextCharacter, nil, nil
        if nextCharacter then
            connect(characterConnections, nextCharacter.ChildAdded, refreshCharacterParts)
            connect(characterConnections, nextCharacter.ChildRemoved, refreshCharacterParts)
            refreshCharacterParts()
        end
        updateHeartbeat()
    end
    function h:setAutoBuy(value)
        if not self.alive then return end
        self.autoBuy = value == true
        cancelPurchase()
        elapsed = 0
        updateHeartbeat()
        if self.autoBuy and type(fireproximityprompt) ~= "function" then
            emit("Auto Buy Needs Fireproximityprompt")
        else
            emit(self.autoBuy and "Auto Buy Active" or "Auto Buy Off")
            if self.autoBuy then attemptPurchase() end
        end
    end
    function h:setRuntime(nextControls, nextAuthority, nextImpactSignal)
        if nextControls then controls = nextControls end
        if type(nextAuthority) == "function" then deps.serverAuthority = nextAuthority end
        if nextImpactSignal then deps.impactSignal = nextImpactSignal end
        if self.antiRagdoll then applyAntiRagdoll() end
    end
    function h:setAntiRagdoll(value)
        if not self.alive then return end
        self.antiRagdoll = value == true
        applyAntiRagdoll()
        emit(self.antiRagdoll and "Anti-Ragdoll Active" or "Anti-Ragdoll Off")
    end
    function h:setLockPosition(value)
        if not self.alive then return end
        local nextValue = value == true
        if nextValue == self.lockPosition and (not nextValue or lockRecord) then return end
        self.lockPosition = nextValue
        if self.lockPosition then capturePosition() else releasePosition() end
        updateHeartbeat()
        emit(self.lockPosition and "Movement Input Locked" or "Position Lock Off")
    end
    function h:stop()
        if not self.alive then return end
        self.alive, self.autoBuy, self.antiRagdoll, self.lockPosition = false, false, false, false
        cancelPurchase()
        if self.heartbeat then self.heartbeat:Disconnect() self.heartbeat = nil end
        disconnect(connections)
        disconnect(characterConnections)
        restoreAntiRagdoll()
        releasePosition()
        table.clear(visiblePrompts)
        visibleCount = 0
        character, humanoid, root, self.characterConnection = nil, nil, nil, nil
    end
    function h:snapshot()
        return {autoBuy = self.autoBuy, antiRagdoll = self.antiRagdoll, lockPosition = self.lockPosition}
    end
    connect(connections, promptService.PromptShown, function(prompt)
        if not h.alive or visiblePrompts[prompt] or visibleCount >= 32 then return end
        local ok, purchase = pcall(brainrotPurchase, prompt)
        if not ok or not purchase then return end
        visiblePrompts[prompt] = {attempted = false}
        visibleCount += 1
        updateHeartbeat()
        if h.autoBuy then attemptPurchase() end
    end)
    connect(connections, promptService.PromptHidden, removePrompt)
    h.characterConnection = connect(connections, player.CharacterAdded, function(nextCharacter)
        if h.alive then bindCharacter(nextCharacter) end
    end)
    connect(connections, player.CharacterRemoving, function(oldCharacter)
        if oldCharacter == character then bindCharacter(nil) end
    end)
    bindCharacter(player.Character)
    if h.autoBuy then h:setAutoBuy(true)
    elseif h.lockPosition then emit("Movement Input Locked")
    elseif h.antiRagdoll then emit("Anti-Ragdoll Active") end
    return h
end

local adminHelper = createAdminHelper(localPlayer, RunService, {}, function(h)
    if h.status == "Purchasing Nearby Brainrot..." then HUB.helperBought = os.clock() end
end, { camera = workspace.CurrentCamera })

local function loadHelperRuntime()
    if HUB.runtimeLoaded then return end
    local authority
    local ok = pcall(function()
        local controllers = ReplicatedStorage:FindFirstChild("Controllers")
        local controller = controllers and controllers:FindFirstChild("CharacterController")
        if controller then HUB.controls = require(controller).Controls end
        local shared = ReplicatedStorage:FindFirstChild("Shared")
        local module = shared and shared:FindFirstChild("ServerAuthority")
        if module then authority = require(module).isEnabled end
    end)
    if not ok then return end
    HUB.runtimeLoaded = true
    adminHelper:setRuntime(HUB.controls, authority)
end

do
    local CollectionService = game:GetService("CollectionService")
    local lastBuy, conn, acc = {}, nil, 0
    local function step()
        local char = localPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local now = os.clock()
        if not root or now - (HUB.helperBought or 0) < 1 then return end
        for _, p in ipairs(CollectionService:GetTagged("AnimalPurchasePrompt")) do
            if p:IsA("ProximityPrompt") and p.Enabled and p:IsDescendantOf(workspace)
                and tostring(p.ActionText):lower():match("^%s*(.-)%s*$") == "purchase"
                and p:GetAttribute("TargetPlayer") ~= localPlayer.UserId
                and p:GetAttribute("Disabled") ~= true then
                local parent, pos = p.Parent, nil
                if parent:IsA("Attachment") then pos = parent.WorldPosition
                elseif parent:IsA("BasePart") then pos = parent.Position
                elseif parent:IsA("Model") then pos = parent:GetPivot().Position end
                if pos and (root.Position - pos).Magnitude <= p.MaxActivationDistance + 1
                    and now - (lastBuy[p] or 0) > 2 then
                    lastBuy[p] = now
                    if type(fireproximityprompt) == "function" then pcall(fireproximityprompt, p) end
                end
            end
        end
    end
    HUB.setBuyScan = function(on)
        if conn then conn:Disconnect() conn = nil end
        lastBuy = {}
        if not on then return end
        conn = RunService.Heartbeat:Connect(function(dt)
            acc += dt
            if acc < 0.15 then return end
            acc = 0
            pcall(step)
        end)
    end
end

-- FPS BOOST: gorseli sadelestirir, kapatinca her seyi eski haline getirir
-- (butonlardan ONCE tanimlanmali)
local Lighting = game:GetService("Lighting")
local fpsSaved = setmetatable({}, { __mode = "k" })
local fpsConns, fpsRun, oldQuality, oldCap = {}, 0, nil, nil

local function fpsSet(obj, prop, value)
    pcall(function()
        local old = obj[prop]
        if old == value then return end
        obj[prop] = value
        local rec = fpsSaved[obj] or {}
        if rec[prop] == nil then rec[prop] = old end
        fpsSaved[obj] = rec
    end)
end

local fpsRemoved = {} -- gecici olarak cikarilanlar -> eski Parent

local function fpsApply(o)
    if o:IsA("BasePart") then
        if o:IsA("Terrain") then return end
        fpsSet(o, "CastShadow", false)
        fpsSet(o, "Reflectance", 0)
        fpsSet(o, "Material", Enum.Material.SmoothPlastic)
        if o:IsA("MeshPart") then fpsSet(o, "TextureID", "") end
    elseif o:IsA("SurfaceAppearance") then -- agir PBR dokular
        local parent = o.Parent
        if parent and pcall(function() o.Parent = nil end) then fpsRemoved[o] = parent end
    elseif o:IsA("SpecialMesh") then
        fpsSet(o, "TextureId", "")
    elseif o:IsA("Decal") then -- Texture da Decal sayilir
        fpsSet(o, "Transparency", 1)
    elseif o:IsA("Shirt") then
        fpsSet(o, "ShirtTemplate", "")
    elseif o:IsA("Pants") then
        fpsSet(o, "PantsTemplate", "")
    elseif o:IsA("ParticleEmitter") or o:IsA("Trail") or o:IsA("Beam") or o:IsA("Smoke")
        or o:IsA("Fire") or o:IsA("Sparkles") or o:IsA("PostEffect") or o:IsA("Light")
        or o:IsA("Highlight") or o:IsA("Clouds") then
        fpsSet(o, "Enabled", false)
    elseif o:IsA("Explosion") then
        fpsSet(o, "Visible", false)
    elseif o:IsA("Atmosphere") then
        fpsSet(o, "Density", 0)
        fpsSet(o, "Haze", 0)
        fpsSet(o, "Glare", 0)
    end
end

local function setFpsBoost(on)
    fpsRun += 1
    local run = fpsRun
    for _, c in ipairs(fpsConns) do c:Disconnect() end
    table.clear(fpsConns)
    if not on then
        for obj, rec in pairs(fpsSaved) do
            for prop, value in pairs(rec) do pcall(function() obj[prop] = value end) end
        end
        table.clear(fpsSaved)
        for obj, parent in pairs(fpsRemoved) do
            if parent:IsDescendantOf(game) then pcall(function() obj.Parent = parent end) end
        end
        table.clear(fpsRemoved)
        if oldQuality then pcall(function() settings().Rendering.QualityLevel = oldQuality end) end
        if oldCap and setfpscap then pcall(setfpscap, oldCap) end
        oldQuality, oldCap = nil, nil
        return
    end
    pcall(function()
        oldQuality = settings().Rendering.QualityLevel
        settings().Rendering.QualityLevel = Enum.QualityLevel.Level01
    end)
    if setfpscap then
        oldCap = (getfpscap and getfpscap()) or 60
        pcall(setfpscap, 999)
    end
    fpsSet(Lighting, "GlobalShadows", false)
    fpsSet(Lighting, "FogEnd", 9e9)
    fpsSet(Lighting, "EnvironmentDiffuseScale", 0)
    fpsSet(Lighting, "EnvironmentSpecularScale", 0)
    local terrain = workspace.Terrain
    fpsSet(terrain, "WaterWaveSize", 0)
    fpsSet(terrain, "WaterWaveSpeed", 0)
    fpsSet(terrain, "WaterReflectance", 0)
    fpsSet(terrain, "Decoration", false)
    for _, root in ipairs({ workspace, Lighting }) do
        fpsConns[#fpsConns + 1] = root.DescendantAdded:Connect(function(o)
            task.defer(function() if run == fpsRun then fpsApply(o) end end)
        end)
    end
    -- parca parca tara, oyun donmasin
    task.spawn(function()
        for _, root in ipairs({ workspace, Lighting }) do
            for i, o in ipairs(root:GetDescendants()) do
                if run ~= fpsRun then return end
                fpsApply(o)
                if i % 500 == 0 then task.wait() end
            end
        end
    end)
end

local gui = Instance.new("ScreenGui")
gui.Name, gui.ResetOnSpawn, gui.DisplayOrder = "SeyhanAAHelper", false, 50
gui.Parent = (gethui and gethui()) or PlayerGui

local function make(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end
local function round(o, r) make("UICorner", { CornerRadius = UDim.new(0, r) }, o) end
local white, dark = Color3.new(1, 1, 1), Color3.fromRGB(24, 24, 28)

local win = make("Frame", { Size = UDim2.fromOffset(160, 131), Position = UDim2.new(0, 20, 0.3, 0),
    BackgroundColor3 = Color3.fromRGB(10, 10, 12), BorderSizePixel = 0, Active = true }, gui)
round(win, 10)
make("UIStroke", { Color = Color3.fromRGB(214, 38, 52), Thickness = 1.2 }, win)

-- TextButton: dokunmayi yakalar, kamera donmez
local bar = make("TextButton", { Size = UDim2.new(1, -28, 0, 28), BackgroundTransparency = 1,
    Text = "  SEYHANHUB  ≡", Font = Enum.Font.GothamBlack, TextSize = 12, TextColor3 = white,
    TextXAlignment = Enum.TextXAlignment.Left, AutoButtonColor = false }, win)
local close = make("TextButton", { Size = UDim2.fromOffset(22, 22), Position = UDim2.new(1, -26, 0, 3),
    BackgroundColor3 = dark, Text = "X", Font = Enum.Font.GothamBold, TextSize = 11,
    TextColor3 = white, BorderSizePixel = 0 }, win)
round(close, 6)

local function toggle(y, name, apply)
    local on = false
    local b = make("TextButton", { Size = UDim2.new(1, -12, 0, 30), Position = UDim2.fromOffset(6, y),
        BackgroundColor3 = dark, Font = Enum.Font.GothamBold, TextSize = 11,
        TextColor3 = white, Text = name .. ": OFF", BorderSizePixel = 0 }, win)
    round(b, 7)
    b.Activated:Connect(function()
        on = not on
        b.Text = name .. (on and ": ON" or ": OFF")
        b.BackgroundColor3 = on and Color3.fromRGB(30, 130, 70) or dark
        apply(on)
    end)
end
toggle(30, "AUTO BUY", function(on)
    adminHelper:setAutoBuy(on)
    HUB.setBuyScan(on)
end)
toggle(63, "ANTI-RAGDOLL", function(on)
    if on then loadHelperRuntime() end
    adminHelper:setAntiRagdoll(on)
    -- kapatinca kontroller kilitli kalmasin
    if not on and HUB.controls then pcall(function() HUB.controls:Enable() end) end
end)
toggle(96, "FPS BOOST", setFpsBoost)

local dragInput, startInput, startPos
bar.InputBegan:Connect(function(input)
    local t = input.UserInputType
    if t == Enum.UserInputType.Touch or t == Enum.UserInputType.MouseButton1 then
        dragInput, startInput, startPos = input, input.Position, win.Position
    end
end)
local moveConn = UIS.InputChanged:Connect(function(input)
    if not dragInput then return end
    local mouse = dragInput.UserInputType == Enum.UserInputType.MouseButton1
        and input.UserInputType == Enum.UserInputType.MouseMovement
    if input == dragInput or mouse then
        local d = input.Position - startInput
        win.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end
end)
local endConn = UIS.InputEnded:Connect(function(input)
    if input == dragInput then dragInput = nil end
end)

local function stop()
    HUB.setBuyScan(false)
    adminHelper:stop()
    setFpsBoost(false)
    moveConn:Disconnect()
    endConn:Disconnect()
    gui:Destroy()
end
_G.__SeyhanAAStop = stop
close.Activated:Connect(stop)
