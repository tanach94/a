--!strict
local Players : Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

-- // modules
local frameworkTypes = require(script.types) 
local listener = require(script.listener)

-- // instances
local sharedFolder = ReplicatedStorage.Shared 
local eventsFolder = script:WaitForChild("eventsFolder")

-- // framework tables
local accessible = {
    sharedModules = {}
} 

local nonAccessible = {
    modules = {} :: any;
    stepFunctions = {};
    proxies = {};
} 

local importantServices = {
    TweenService = game:GetService("TweenService");
    ReplicatedStorage = game:GetService("ReplicatedStorage");
    RunService = game:GetService("RunService");
    Camera = workspace.Camera;
    Players = game:GetService("Players");
    ServerScriptService = game:GetService("ServerScriptService");
    ServerStorage = game:GetService("ServerStorage");
    Lighting = game:GetService("Lighting");
} :: frameworkTypes.ImportantServices

-- // framework variables
local NETWORK_TYPE : string = RunService:IsClient() and "Client" or "Server"
local REMOTE_NAME : string = "Remote "
local FUNCTION_NAME : string = "Function "

-- // framework connections
local heartBeatConnection : RBXScriptConnection
local playerRemovingConnection : RBXScriptConnection
local playerAddedConnection : RBXScriptConnection

-- // client variables
local player : Player?, playerScriptsFolder : StarterPlayerScripts?
local clientControllers : Folder?

-- // server variables
local servicesFolder : Folder? 

-- // shared variables
local currentModules : any

if NETWORK_TYPE == "Client" then -- // detects who called this module, if client or server
    player = Players.LocalPlayer :: Player
    playerScriptsFolder = player.PlayerScripts
    clientControllers = playerScriptsFolder.Controllers
    currentModules = clientControllers 
else
    servicesFolder = ServerScriptService.Services
    currentModules = servicesFolder
end

-- // setup functions, from first to last.
local function PlayerAdded(sPlayer : Player)
    for _, moduleContains in pairs(nonAccessible.modules) do 
        local playerAddedFunction = moduleContains.PlayerAdded :: (Player) -> ()
        if playerAddedFunction and typeof(playerAddedFunction) == "function" then
            playerAddedFunction(sPlayer)
        end
    end
end

local function PlayerRemoving(sPlayer : Player)
    if listener.spammers[sPlayer] then
        listener.spammers[sPlayer] = nil
    end

    if listener.spammersInfo[sPlayer] then
        listener.spammersInfo[sPlayer] = nil
    end

    for _, moduleContains in pairs(nonAccessible.modules) do 
        local playerLeavingFunction = moduleContains.PlayerRemoving :: (Player) -> ()
        if playerLeavingFunction and typeof(playerLeavingFunction) == "function" then
            playerLeavingFunction(sPlayer)
        end
    end
end

local function Fetch(_, moduleName : string) : {}?
    if not moduleName then return nil end 
    if nonAccessible.proxies[moduleName] then
        return nonAccessible.proxies[moduleName]
    end

    local maxSendData : number = 20
    local send : number = 0
    local saveTime : any = nil

    local proxy = {} 

    local function spamProtecting() : boolean?
        local delay : any = 1

        if saveTime then
            delay = os.clock() - saveTime
        end

        saveTime = os.clock()

        if delay <= 1 then
            send += 1
        else
            send = 0
        end

        if send >= maxSendData then
            return true
        end

        return nil
    end

    local metatable = {
        __index = function(_,key)
            return {
                Fire = function(_,...)
                    if spamProtecting() then return end 

                    if NETWORK_TYPE == "Client" then
                        eventsFolder.RemoteEvent:FireServer(moduleName, key, ...)
                    else
                        local _table = {...}
                        local plr = _table[1]

                        if not plr then return end 
                        if typeof(plr) ~= "Instance" then return end 
                        if not plr:IsDescendantOf(Players) then warn("Pass player if you want fire client.") return end 

                        table.remove(_table, 1)

                        eventsFolder.RemoteEvent:FireClient(plr, moduleName, key, unpack(_table))
                    end
                end,

                Invoke = function(_,...)
                    if spamProtecting() then return end

                    if NETWORK_TYPE == "Client" then
                        return eventsFolder.RemoteFunction:InvokeServer(moduleName, key, ...)
                    end
                end,  
            }
        end,
    }

    local metaProx = setmetatable(proxy,metatable)
    nonAccessible.proxies[moduleName] = metaProx
    return metaProx
end

local function Get(moduleName: string) : {}?
    local module = nonAccessible.modules[moduleName]

    if not module then
        warn(`[framework]: couldn't find module {moduleName} {debug.traceback()}.`)
    end

    return module
end

local function Step(dt : number)
    local stepFunctionsTable = nonAccessible.stepFunctions :: any 
    for moduleName : string, stepFunction : (number) -> () in pairs(stepFunctionsTable) do
        task.spawn(function()
            stepFunction(dt)
        end)
    end
end

local function Load()
    -- // first loads all shared modules and put them in table.
    for _, sM in pairs(sharedFolder:GetChildren()) do 
        if sM:IsA("ModuleScript") then
            local sMName = sM.Name
            local success, result : any = pcall(require, sM) -- // safely requiring.
            if success then
                accessible.sharedModules[sMName] = result -- // adds required module in shared module
            else
                warn(`[framework]: {sM} couldn't get required. Error: {result} // {debug.traceback()}`)
            end
        end
    end

    -- // first load modules
    for _, mM in pairs(currentModules:GetChildren()) do 
        if mM:IsA("ModuleScript") then
            local mMName = mM.Name
            local success, result : any = pcall(require, mM)
            if success and typeof(result) == "table" then
                nonAccessible.modules[mMName] = result

                local stepFunction = result.Step
                if stepFunction and typeof(stepFunction) == "function" then
                    nonAccessible.stepFunctions[mMName] = stepFunction
                end

                result.GetModule = accessible.sharedModules
                result.GetService = Get
                result.Fetch = Fetch
                result.GetLocator = importantServices
            else
                warn(`[framework]: Couldn't load {mMName} module, Error: {result} {debug.traceback()}`)
            end
        end
    end

    -- 2. Initialize (Allowing for fGet to work between modules)
    for name, module in pairs(nonAccessible.modules) do
        if module.Init then
            local success, err : any = pcall(module.Init)
            if not success then warn(`[framework]: Init failed for {name} {debug.traceback()}`) end
        end
    end

    return true -- // all important modules are loaded.
end

local function Start()
    local nonAccessibleModules = nonAccessible.modules :: any

    for mMName : string , mContatins : {} in pairs(nonAccessibleModules) do
        local startFunction = mContatins.Start :: (string)?

        if startFunction and typeof(startFunction) == "function" then
            local success, result = pcall(startFunction)
            if not success then
                warn(`[framework]: Couldn't start function. Error: {result} // {debug.traceback()}`)
            end
        end
    end
end

local function frameworkSetup()
    local startTime = os.clock()
    local importantModulesLoaded = Load() -- // wait so all important modules are loaded
    local endTime = os.clock() - startTime
    local shortedEndTime = string.format("%.2f", endTime * 100000)

    print(`[framework]: game is loaded in {shortedEndTime} ms {NETWORK_TYPE}`)

    listener.fire(nonAccessible) 
    
    -- // all modules loaded, now call start
    Start()

    for _, jPlayer : Player in pairs(Players:GetPlayers()) do 
        PlayerAdded(jPlayer)
    end
    
    if playerAddedConnection then playerAddedConnection:Disconnect() end
    playerAddedConnection = Players.PlayerAdded:Connect(PlayerAdded)

    return nil
end

-- // framework connections
if heartBeatConnection then heartBeatConnection:Disconnect() end
if playerRemovingConnection then playerRemovingConnection:Disconnect() end

heartBeatConnection = RunService.Heartbeat:Connect(Step)
playerRemovingConnection = Players.PlayerRemoving:Connect(PlayerRemoving)

return frameworkSetup()
