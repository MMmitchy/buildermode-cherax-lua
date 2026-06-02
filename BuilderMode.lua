-- BuilderMode.lua (Fixed & Enhanced - Cherax API Edition)
-- Fixes: Prop Blacklisting, Ghosting Previews, Missing DLC props, Lua ordering
-- FIXED: Visual entity scaling via direct transformation matrix manipulation!
-- ADDED: JSON Cherax Entity Exporter, Player/World Building support, Slider resets.
-- FIXED: Solid Physics Collisions on attached ramps!
-- ADDED: JSON Importer/Editor functionality + Physics Mode UI!

-- ── Native hashes ─────────────────────────────────────────────────────────────
local N = {
    REQUEST_MODEL           = 0x963D27A58DF860AC,
    HAS_MODEL_LOADED        = 0x98A4EB5D89A0C952,
    SET_MODEL_NO_LONGER     = 0xE532F5D78798DAAB,
    IS_MODEL_VALID          = 0xC0296A2EDF545E92,
    CREATE_OBJECT           = 0x509D5878EB39E842,
    ATTACH_ENTITY_TO_ENTITY = 0x6B9BBD38AB0796DF,
    GET_ENTITY_BONE_INDEX   = 0xFB71170B7E76ACBA,
    GET_BONE_WORLD_POS      = 0x44A8FCB8ED227738,
    GET_ENTITY_COORDS       = 0x3FEF770D40960D5A,
    SET_ENTITY_ALPHA        = 0x44A0870B7E92D7C0,
    SET_ENTITY_COLLISION    = 0x1A9205C1B9EE827F,
    SET_ENTITY_VISIBLE      = 0xEA1C610A04DB6BBB,
    SET_ENTITY_MISSION      = 0xAD738C3085FE7E11,
    DELETE_ENTITY           = 0xAE3CBE5BF394C9C9,
    DOES_ENTITY_EXIST       = 0x7239B21A38F536BA,
    GET_ENTITY_MODEL        = 0x9F47B058362C84B5,
    GET_PED_VEHICLE         = 0x9A9112A0FE9A4713,
    GET_VEHICLE_COLOURS     = 0xA19435F193E081AC,
    GET_CAM_COORD           = 0x14D6F5678D8F1B37,
    GET_CAM_ROT             = 0x5B4E4C817FCC2DFB,
    DISABLE_CONTROL         = 0xFE99B66D079CF6BC,
    CTRL_JUST_PRESSED       = 0x91AEF906BCA88877,
    DRAW_RECT               = 0x3A618A217E5154F0,
    DRAW_LINE               = 0x6B7256074AE34680,
    SET_TEXT_COLOUR         = 0xBE6B23FFA53FB442,
    SET_TEXT_ENTRY          = 0x25FBB336DF1804CB,
    ADD_TEXT_COMPONENT      = 0x6C188BE134E074AA,
    DRAW_TEXT_2D            = 0xCD015E5BB0D96A57,
    PLAY_SOUND_FE           = 0x67C540AA08E4A6F5,
    IS_ENTITY_A_VEHICLE     = 0xBE80E46CB40DEF42,
    IS_ENTITY_A_PED         = 0x524AC5ECEA15343E,
    IS_ENTITY_AN_OBJECT     = 0x8D68C8FD0FACA94E,
}

-- ── State ─────────────────────────────────────────────────────────────────────
local state = {
    isOpen           = true,
    noclipEnabled    = false,
    baseHandle       = 0,
    baseModelHash    = 0,
    manualBase       = false,
    attachments      = {},
    activeIdx        = 1,
    searchFilter     = "",
    allProps         = {},
    filteredProps    = {},
    blacklistedProps = {},
    currentlyHovered = nil,
    lastHovered      = nil,
    previewHandle    = 0,
    previewTicket    = 0,
    previewScaleX    = 1.0,
    previewScaleY    = 1.0,
    previewScaleZ    = 1.0,
    inputBone        = "chassis",
    isTargeting      = false,
    hoveredBoneIdx   = -1,
    vBones           = {},
    nudgeStep        = 0.05,
    logTick          = 0,
    matrixOffset     = 0,
    matrixStride     = 12,
    matrixDebug      = {},
    matrixScanDone   = false,
    matrixManual     = 0,
    enforcerLastMag  = 0,
    importFilename   = "00sk8park.json",
}

local BONE_NAMES = {
    "chassis","bodyshell","windscreen","bumper_f","bumper_r",
    "seat_dside_f","seat_pside_f","seat_dside_r","seat_pside_r",
    "steeringwheel","wheel_lf","wheel_rf","wheel_lr","wheel_rr",
    "door_dside_f","door_pside_f","door_dside_r","door_pside_r",
    "bonnet","boot","roof","exhaust","steering",
}

local PED_BONES = {
    "IK_Root", "SKEL_Pelvis", "SKEL_Spine0", "SKEL_Spine1", "SKEL_Spine2", "SKEL_Spine3",
    "SKEL_Head", "SKEL_L_Clavicle", "SKEL_R_Clavicle", "SKEL_L_Hand", "SKEL_R_Hand",
    "SKEL_L_Foot", "SKEL_R_Foot"
}

local blacklistPath = FileMgr.GetMenuRootPath() .. "\\Lua\\BuilderBlacklist.txt"

-- ── Helpers ───────────────────────────────────────────────────────────────────
local function safeHash(name)
    if type(name) == "string" then
        local n = tonumber(name)
        if n then return n end
        return Natives.InvokeInt(0xD24D37CC275948CC, name)
    end
    return name
end

local function entityExists(h)
    if not h or h == 0 then return false end
    local ok, r = pcall(Natives.InvokeBool, N.DOES_ENTITY_EXIST, h)
    return ok and r
end

local function safeDelete(handle)
    if not entityExists(handle) then return end
    pcall(Natives.InvokeVoid, N.SET_ENTITY_MISSION, handle, true, true)
    local ptr = Memory.Alloc(8)
    if ptr and ptr ~= 0 then
        Memory.WriteInt(ptr, handle)
        pcall(Natives.InvokeVoid, N.DELETE_ENTITY, ptr)
        Memory.Free(ptr)
    end
end

local function eulerToQuat(pitch, roll, yaw)
    local cr = math.cos(math.rad(roll) * 0.5)
    local sr = math.sin(math.rad(roll) * 0.5)
    local cp = math.cos(math.rad(pitch) * 0.5)
    local sp = math.sin(math.rad(pitch) * 0.5)
    local cy = math.cos(math.rad(yaw) * 0.5)
    local sy = math.sin(math.rad(yaw) * 0.5)

    local qx = sp * cr * cy - cp * sr * sy
    local qy = cp * sr * cy + sp * cr * sy
    local qz = cp * cr * sy - sp * sr * cy
    local qw = cp * cr * cy + sp * sr * sy

    return qx, qy, qz, qw
end

local function DrawResettableSlider(label, id, val, min, max, defaultVal, format)
    if ImGui.Button("R##" .. id) then 
        return defaultVal, true 
    end
    ImGui.SameLine()
    ImGui.SetNextItemWidth(-1)
    local nVal, cVal = ImGui.SliderFloat(label .. "##" .. id, val, min, max, format)
    if ImGui.IsItemHovered() and ImGui.IsMouseDoubleClicked(0) then
        return defaultVal, true
    end
    return nVal, cVal
end

-- ── List Management ───────────────────────────────────────────────────────────
local function filterProps()
    state.filteredProps = {}
    local lower = state.searchFilter:lower()
    for _, p in ipairs(state.allProps) do
        if p:lower():find(lower, 1, true) then
            table.insert(state.filteredProps, p)
        end
    end
end

local function loadBlacklist()
    if FileMgr.DoesFileExist(blacklistPath) then
        local content = FileMgr.ReadFileContent(blacklistPath)
        if content then
            for line in content:gmatch("[^\r\n]+") do
                state.blacklistedProps[line:match("^%s*(.-)%s*$")] = true
            end
        end
    end
end

local function saveToBlacklist(propName)
    propName = tostring(propName)
    if not propName or propName == "" or state.blacklistedProps[propName] then return end
    
    state.blacklistedProps[propName] = true
    local newAll = {}
    for _, p in ipairs(state.allProps) do
        if not state.blacklistedProps[p] then 
            table.insert(newAll, p) 
        end
    end
    state.allProps = newAll
    filterProps()
    
    local out = ""
    for k, _ in pairs(state.blacklistedProps) do 
        out = out .. k .. "\n" 
    end
    FileMgr.WriteFileContent(blacklistPath, out)
end

local function loadModel(propName, ticket)
    local hash = safeHash(propName)
    if not Natives.InvokeBool(N.IS_MODEL_VALID, hash) then
        saveToBlacklist(propName)
        return false
    end
    Natives.InvokeVoid(N.REQUEST_MODEL, hash)
    for t = 1, 200 do
        if ticket and state.previewTicket ~= ticket then
            Natives.InvokeVoid(N.SET_MODEL_NO_LONGER, hash)
            return false
        end
        if Natives.InvokeBool(N.HAS_MODEL_LOADED, hash) then 
            return true 
        end
        Script.Yield(10)
    end
    Natives.InvokeVoid(N.SET_MODEL_NO_LONGER, hash)
    saveToBlacklist(propName)
    return false
end

-- ── Core Builders ─────────────────────────────────────────────────────────────
local function getBoneIndex(entHandle, boneName)
    if not boneName or boneName == "" then return 0 end
    local num = tonumber(boneName)
    if num then return num end
    local idx = Natives.InvokeInt(N.GET_ENTITY_BONE_INDEX, entHandle, boneName)
    if idx and idx ~= -1 then
        return idx
    end
    return 0
end

local function getCamPos()
    local x, y, z = Natives.InvokeV3(N.GET_CAM_COORD)
    return x or 0.0, y or 0.0, z or 0.0
end

local function getCanvasVehicle()
    local ped = GTA.GetLocalPed()
    if ped then
        local h = GTA.PointerToHandle(ped)
        if h ~= 0 then
            local v = Natives.InvokeInt(N.GET_PED_VEHICLE, h, false)
            if v and v ~= 0 then return v end
            v = Natives.InvokeInt(N.GET_PED_VEHICLE, h, true)
            if v and v ~= 0 then return v end
        end
    end
    local last = Natives.InvokeInt(0xB6997A7EB3F5C8C0)
    if last and last ~= 0 then
        return last
    end
    return 0
end

local function rawAttach(propHandle, boneIdx, x, y, z, rx, ry, rz, collisionEnabled)
    if not entityExists(propHandle) or not entityExists(state.baseHandle) then return end
    Natives.InvokeVoid(N.ATTACH_ENTITY_TO_ENTITY,
        propHandle, state.baseHandle, boneIdx,
        x + 0.0, y + 0.0, z + 0.0,
        rx + 0.0, ry + 0.0, rz + 0.0,
        false, false, collisionEnabled, false, 0, true, false
    )
end

-- =======================================================
-- MATRIX-BASED ENTITY SCALING  (AUTO-DETECT)
-- =======================================================
local VALID_STRIDES = {12, 16}

local function scanForMatrix(handle)
    if not entityExists(handle) then return nil, nil, nil end
    local memPtr = GTA.HandleToPointer(handle)
    if not memPtr then return nil, nil, nil end
    local addr = memPtr:GetAddress()
    if not addr or addr == 0 then return nil, nil, nil end

    local bestOff = nil
    local bestStride = 12
    local bestScore = 999.0
    local bestInfo = nil

    for off = 0x00, 0xF0, 4 do
        for _, stride in ipairs(VALID_STRIDES) do
            local ok, rows = pcall(function()
                local r = {}
                for row = 0, 2 do
                    local roff = row * stride
                    local x = Memory.ReadFloat(addr + off + roff)
                    local y = Memory.ReadFloat(addr + off + roff + 4)
                    local z = Memory.ReadFloat(addr + off + roff + 8)
                    r[row] = {x = x, y = y, z = z}
                end
                return r
            end)
            
            if ok then
                local r0, r1, r2 = rows[0], rows[1], rows[2]
                
                if r0.x == r0.x and r1.x == r1.x and r2.x == r2.x then
                    local m0 = math.sqrt(r0.x*r0.x + r0.y*r0.y + r0.z*r0.z)
                    local m1 = math.sqrt(r1.x*r1.x + r1.y*r1.y + r1.z*r1.z)
                    local m2 = math.sqrt(r2.x*r2.x + r2.y*r2.y + r2.z*r2.z)
                    
                    if m0 >= 0.1 and m0 <= 5.0 and m1 >= 0.1 and m1 <= 5.0 and m2 >= 0.1 and m2 <= 5.0 then
                        local d01 = r0.x*r1.x + r0.y*r1.y + r0.z*r1.z
                        local d02 = r0.x*r2.x + r0.y*r2.y + r0.z*r2.z
                        local d12 = r1.x*r2.x + r1.y*r2.y + r1.z*r2.z

                        local orthoScore = math.abs(d01) + math.abs(d02) + math.abs(d12)
                        local magError   = math.abs(m0 - 1.0) + math.abs(m1 - 1.0) + math.abs(m2 - 1.0)
                        local totalScore = orthoScore + magError * 0.5

                        if totalScore < bestScore then
                            bestScore  = totalScore
                            bestOff    = off
                            bestStride = stride
                            bestInfo   = {
                                offset = off, stride = stride, score = totalScore,
                                rows = {
                                    {x = r0.x, y = r0.y, z = r0.z, mag = m0},
                                    {x = r1.x, y = r1.y, z = r1.z, mag = m1},
                                    {x = r2.x, y = r2.y, z = r2.z, mag = m2},
                                },
                                dots = {d01 = d01, d02 = d02, d12 = d12},
                            }
                        end
                    end
                end
            end
        end
    end
    return bestOff, bestStride, bestInfo
end

local function setEntityMatrixScale(handle, scaleX, scaleY, scaleZ)
    if not entityExists(handle) then return false end
    local memPtr = GTA.HandleToPointer(handle)
    if not memPtr then return false end
    local addr = memPtr:GetAddress()
    if not addr or addr == 0 then return false end

    local moff = state.matrixManual and state.matrixManual ~= 0 and state.matrixManual or state.matrixOffset
    local mstride = state.matrixStride
    if not moff or moff == 0 then return false end

    scaleX = scaleX or 1.0
    scaleY = scaleY or scaleX
    scaleZ = scaleZ or scaleX
    if scaleX < 0.01 then scaleX = 0.01 end
    if scaleY < 0.01 then scaleY = 0.01 end
    if scaleZ < 0.01 then scaleZ = 0.01 end

    local base = addr + moff
    local scales = {scaleX, scaleY, scaleZ}
    local wroteAny = false

    for row = 0, 2 do
        local off = row * mstride
        local x = Memory.ReadFloat(base + off)
        local y = Memory.ReadFloat(base + off + 4)
        local z = Memory.ReadFloat(base + off + 8)

        local len = math.sqrt(x * x + y * y + z * z)
        if len > 0.0001 then
            local ratio = scales[row + 1] / len
            Memory.WriteFloat(base + off,     x * ratio)
            Memory.WriteFloat(base + off + 4, y * ratio)
            Memory.WriteFloat(base + off + 8, z * ratio)
            wroteAny = true
        end
    end
    
    if wroteAny then
        local vx = Memory.ReadFloat(base)
        local vy = Memory.ReadFloat(base + 4)
        local vz = Memory.ReadFloat(base + 8)
        state.enforcerLastMag = math.sqrt(vx*vx + vy*vy + vz*vz)
    end
    
    return wroteAny
end

local function runScaleEnforcer()
    for _, att in ipairs(state.attachments) do
        local sx = att.scaleX or 1.0
        local sy = att.scaleY or 1.0
        local sz = att.scaleZ or 1.0
        if sx ~= 1.0 or sy ~= 1.0 or sz ~= 1.0 then 
            setEntityMatrixScale(att.handle, sx, sy, sz) 
        end
    end
    
    if state.previewHandle ~= 0 then
        local psx = state.previewScaleX or 1.0
        local psy = state.previewScaleY or 1.0
        local psz = state.previewScaleZ or 1.0
        if psx ~= 1.0 or psy ~= 1.0 or psz ~= 1.0 then 
            setEntityMatrixScale(state.previewHandle, psx, psy, psz) 
        end
    end
end

local function ensureMatrixOffset(handle)
    if state.matrixScanDone and state.matrixOffset and state.matrixOffset ~= 0 then 
        return 
    end
    
    if not handle or handle == 0 or not entityExists(handle) then 
        return 
    end
    
    Script.QueueJob(function()
        Script.Yield(5)
        state.matrixScanDone = true
        local off, stride, info = scanForMatrix(handle)
        if off and off ~= 0 and info then
            state.matrixOffset  = off
            state.matrixStride  = stride or 12
            state.matrixDebug   = info
        end
    end)
end

local function forceRescanMatrix()
    state.matrixOffset = 0
    state.matrixDebug = {}
    state.matrixScanDone = false
    
    local h = 0
    if #state.attachments > 0 then
        h = state.attachments[1].handle
    elseif state.previewHandle ~= 0 then
        h = state.previewHandle
    end
    
    if h and h ~= 0 then 
        ensureMatrixOffset(h) 
    else 
        GUI.AddToast("Builder", "No prop to scan.", 3000) 
    end
end

local function updateAttachmentPos(att)
    if not att or not entityExists(att.handle) then return end
    Script.QueueJob(function()
        local boneIdx = getBoneIndex(state.baseHandle, att.bone)
        rawAttach(att.handle, boneIdx, att.x, att.y, att.z, att.rx, att.ry, att.rz, true)
    end)
end

local function refreshPreview()
    if state.previewHandle == 0 then return end
    local att = state.attachments[state.activeIdx]
    if not att then return end

    Script.QueueJob(function()
        if state.previewHandle == 0 or not entityExists(state.previewHandle) or not entityExists(state.baseHandle) then 
            return 
        end
        local boneIdx = getBoneIndex(state.baseHandle, state.inputBone)
        rawAttach(state.previewHandle, boneIdx, att.x, att.y, att.z, att.rx, att.ry, att.rz, false)
        state.previewScaleX = att.scaleX or 1.0
        state.previewScaleY = att.scaleY or 1.0
        state.previewScaleZ = att.scaleZ or 1.0
    end)
end

local function loadProps()
    loadBlacklist()
    local candidates = {
        FileMgr.GetMenuRootPath() .. "\\Lua\\Constructor\\Assets\\ObjectList.txt",
        FileMgr.GetMenuRootPath() .. "\\Lua\\BuilderMode\\ObjectList.txt",
    }
    for _, path in ipairs(candidates) do
        if FileMgr.DoesFileExist(path) then
            local content = FileMgr.ReadFileContent(path)
            if content and #content > 0 then
                for line in content:gmatch("[^\r\n]+") do
                    line = line:match("^%s*(.-)%s*$") or ""
                    if #line > 1 and not state.blacklistedProps[line] then 
                        table.insert(state.allProps, line) 
                    end
                end
                state.filteredProps = {table.unpack(state.allProps)}
                return
            end
        end
    end
    
    local fallback = { 
        "prop_barrier_work02a", "prop_barrier_work01a", "prop_barrel_01a", 
        "prop_dumpster_01a", "prop_crate_01a", "prop_cone_01a", 
        "prop_boxpile_01a", "prop_rub_trolley01a", "prop_mp_ramp_01"
    }
    for _, p in ipairs(fallback) do 
        table.insert(state.allProps, p) 
    end
    state.filteredProps = {table.unpack(state.allProps)}
end

loadProps()

-- =======================================================
-- CHERAX JSON FORMAT PARSER & EXPORTER
-- =======================================================
local function to_uint(val)
    return (tonumber(val) or 0) & 0xFFFFFFFF
end

local function fmt_float(v)
    local s = tostring(v)
    if not s:find("%.") then s = s .. ".0" end
    return s
end

local function parseJsonSimple(text)
    local pos = 1
    local function nextChar()
        while pos <= #text do
            local c = text:sub(pos, pos)
            if not c:match("%s") then return c end
            pos = pos + 1
        end
        return nil
    end

    local parseValue

    local function parseString()
        pos = pos + 1 
        local res = ""
        while pos <= #text do
            local c = text:sub(pos, pos)
            if c == '"' then
                pos = pos + 1
                return res
            end
            if c == '\\' then
                pos = pos + 1
                c = text:sub(pos, pos)
            end
            res = res .. c
            pos = pos + 1
        end
        return res
    end

    local function parseNumber()
        local start = pos
        while pos <= #text do
            local c = text:sub(pos, pos)
            if not c:match("[%d%.%-eE%+]") then break end
            pos = pos + 1
        end
        return tonumber(text:sub(start, pos - 1))
    end

    local function parseObject()
        pos = pos + 1 
        local res = {}
        while pos <= #text do
            local c = nextChar()
            if c == '}' then
                pos = pos + 1
                return res
            end
            if c == ',' then
                pos = pos + 1
                c = nextChar()
            end
            if c == '"' then
                local key = parseString()
                c = nextChar()
                if c == ':' then
                    pos = pos + 1
                    res[key] = parseValue()
                end
            else
                break
            end
        end
        return res
    end

    local function parseArray()
        pos = pos + 1 
        local res = {}
        local idx = 1
        while pos <= #text do
            local c = nextChar()
            if c == ']' then
                pos = pos + 1
                return res
            end
            if c == ',' then
                pos = pos + 1
                c = nextChar()
            end
            res[idx] = parseValue()
            idx = idx + 1
        end
        return res
    end

    parseValue = function()
        local c = nextChar()
        if not c then return nil end
        if c == '"' then return parseString() end
        if c == '{' then return parseObject() end
        if c == '[' then return parseArray() end
        if c:match("[%d%-]") then return parseNumber() end
        if text:sub(pos, pos + 3) == "true" then pos = pos + 4 return true end
        if text:sub(pos, pos + 4) == "false" then pos = pos + 5 return false end
        if text:sub(pos, pos + 3) == "null" then pos = pos + 4 return nil end
        pos = pos + 1
        return nil
    end

    local success, result = pcall(parseValue)
    if success then return result else return nil end
end

local function exportVehicleJSON()
    if state.baseHandle == 0 or not entityExists(state.baseHandle) then
        GUI.AddToast("Builder", "No canvas to export!", 3000)
        return
    end
    
    local safeModelHash = to_uint(state.baseModelHash)

    local j = {}
    table.insert(j, '{')
    table.insert(j, '\t"format": "Cherax Entity",')
    table.insert(j, '\t"type": 1,')
    table.insert(j, string.format('\t"model": %.0f,', safeModelHash))
    table.insert(j, '\t"baseFlags": 1073808655,')
    
    table.insert(j, '\t"mods": {')
    for i = 0, 49 do 
        table.insert(j, '\t\t"mod' .. i .. '": {')
        table.insert(j, '\t\t\t"index": 0,')
        table.insert(j, '\t\t\t"variation": false')
        if i < 49 then
            table.insert(j, '\t\t},')
        else
            table.insert(j, '\t\t}')
        end
    end
    table.insert(j, '\t},')

    table.insert(j, '\t"wheelType": 1,')
    table.insert(j, '\t"tyreSmokeColor": {')
    table.insert(j, '\t\t"r": 255,')
    table.insert(j, '\t\t"g": 255,')
    table.insert(j, '\t\t"b": 255')
    table.insert(j, '\t},')
    
    table.insert(j, '\t"neonKits": {')
    table.insert(j, '\t\t"left": false,')
    table.insert(j, '\t\t"right": false,')
    table.insert(j, '\t\t"front": false,')
    table.insert(j, '\t\t"back": false,')
    table.insert(j, '\t\t"color": {')
    table.insert(j, '\t\t\t"r": 255,')
    table.insert(j, '\t\t\t"g": 0,')
    table.insert(j, '\t\t\t"b": 255')
    table.insert(j, '\t\t}')
    table.insert(j, '\t},')

    local prim, sec = 39, 10
    if Natives.InvokeBool(N.IS_ENTITY_A_VEHICLE, state.baseHandle) then
        local p1 = Memory.AllocInt()
        local p2 = Memory.AllocInt()
        pcall(function()
            Natives.InvokeVoid(N.GET_VEHICLE_COLOURS, state.baseHandle, p1, p2)
            prim = Memory.ReadInt(p1)
            sec  = Memory.ReadInt(p2)
        end)
        Memory.Free(p1)
        Memory.Free(p2)
    end

    table.insert(j, '\t"primaryColor": ' .. prim .. ',')
    table.insert(j, '\t"secondaryColor": ' .. sec .. ',')
    table.insert(j, '\t"pearlescentColor": 23,')
    table.insert(j, '\t"isPrimaryColorCustom": false,')
    table.insert(j, '\t"customPrimaryColor": {')
    table.insert(j, '\t\t"r": 0,')
    table.insert(j, '\t\t"g": 0,')
    table.insert(j, '\t\t"b": 0')
    table.insert(j, '\t},')
    table.insert(j, '\t"isSecondaryColorCustom": false,')
    table.insert(j, '\t"customSecondaryColor": {')
    table.insert(j, '\t\t"r": 0,')
    table.insert(j, '\t\t"g": 0,')
    table.insert(j, '\t\t"b": 0')
    table.insert(j, '\t},')
    table.insert(j, '\t"windowTint": 0,')
    table.insert(j, '\t"wheelColor": 0,')
    table.insert(j, '\t"interiorColor": 19,')
    table.insert(j, '\t"dashBoardColor": 156,')
    table.insert(j, '\t"plateText": "BUILDER",')
    
    if #state.attachments > 0 then
        table.insert(j, '\t"plateTextIndex": 0,')
        table.insert(j, '\t"attachments":[')
        for i, att in ipairs(state.attachments) do
            local qx, qy, qz, qw = eulerToQuat(att.rx, att.ry, att.rz)
            
            local otherBone = getBoneIndex(state.baseHandle, att.bone)
            if otherBone == 0 and att.bone ~= "chassis" then otherBone = -1 end
            
            local attHash = to_uint(safeHash(att.model))

            local eFlags = 18562
            local eBaseFlags = 66823
            if att.physicsMode == 1 then
                eFlags = 802946
                eBaseFlags = 1073939743
            elseif att.physicsMode == 2 then
                eFlags = att.customFlags or 18562
                eBaseFlags = att.customBaseFlags or 66823
            end
            
            table.insert(j, '\t\t{')
            table.insert(j, '\t\t\t"data": {')
            table.insert(j, '\t\t\t\t"offset": {')
            table.insert(j, '\t\t\t\t\t"x": ' .. fmt_float(att.x) .. ',')
            table.insert(j, '\t\t\t\t\t"y": ' .. fmt_float(att.y) .. ',')
            table.insert(j, '\t\t\t\t\t"z": ' .. fmt_float(att.z))
            table.insert(j, '\t\t\t\t},')
            table.insert(j, '\t\t\t\t"parentOffset": {')
            table.insert(j, '\t\t\t\t\t"x": 0.0,')
            table.insert(j, '\t\t\t\t\t"y": 0.0,')
            table.insert(j, '\t\t\t\t\t"z": 0.0')
            table.insert(j, '\t\t\t\t},')
            table.insert(j, '\t\t\t\t"quat": {')
            table.insert(j, '\t\t\t\t\t"x": ' .. fmt_float(qx) .. ',')
            table.insert(j, '\t\t\t\t\t"y": ' .. fmt_float(qy) .. ',')
            table.insert(j, '\t\t\t\t\t"z": ' .. fmt_float(qz) .. ',')
            table.insert(j, '\t\t\t\t\t"w": ' .. fmt_float(qw))
            table.insert(j, '\t\t\t\t},')
            table.insert(j, '\t\t\t\t"otherBone": ' .. otherBone .. ',')
            table.insert(j, '\t\t\t\t"myBone": -1,')
            table.insert(j, '\t\t\t\t"flags": ' .. eFlags)
            table.insert(j, '\t\t\t},')
            table.insert(j, '\t\t\t"entity": {')
            table.insert(j, '\t\t\t\t"format": "Cherax Entity",')
            table.insert(j, '\t\t\t\t"type": 3,')
            table.insert(j, string.format('\t\t\t\t"model": %.0f,', attHash))
            table.insert(j, '\t\t\t\t"baseFlags": ' .. eBaseFlags)
            table.insert(j, '\t\t\t}')
            
            if i < #state.attachments then
                table.insert(j, '\t\t},')
            else
                table.insert(j, '\t\t}')
            end
        end
        table.insert(j, '\t]')
    else
        table.insert(j, '\t"plateTextIndex": 0')
    end
    
    table.insert(j, '}')

    local out  = table.concat(j, "\n") .. "\n"
    local path = FileMgr.GetMenuRootPath() .. "\\BuilderExport_" .. string.format("%.0f", safeModelHash) .. ".json"

    if FileMgr.WriteFileContent(path, out) then
        GUI.AddToast("Builder", "Exported JSON! -> " .. path, 5000, eToastPos.TOP_RIGHT)
        pcall(Logger.Log, eLogColor.GREEN, "Builder", "JSON Export written to " .. path)
    else
        GUI.AddToast("Builder", "Export FAILED.", 3000)
    end
end

local function importVehicleJSON(filename)
    if not filename or filename == "" then return end

    if not filename:lower():match("%.json$") then filename = filename .. ".json" end

    local candidates = {
        FileMgr.GetMenuRootPath() .. "\\" .. filename,
        FileMgr.GetMenuRootPath() .. "\\Lua\\" .. filename,
        FileMgr.GetMenuRootPath() .. "\\Lua\\!ChatCommands\\Vehicles\\" .. filename,
        FileMgr.GetMenuRootPath() .. "\\Vehicles\\" .. filename
    }

    local path = nil
    for _, p in ipairs(candidates) do
        if FileMgr.DoesFileExist(p) then path = p; break end
    end

    if not path then
        GUI.AddToast("Builder", "File not found: " .. filename, 3000)
        return
    end

    local content = FileMgr.ReadFileContent(path)
    local json = parseJsonSimple(content)

    if not json or not json.attachments then
        GUI.AddToast("Builder", "Failed to parse JSON or no attachments.", 3000)
        return
    end

    Script.QueueJob(function()
        -- Auto-spawn base if none exists
        if state.baseHandle == 0 or not entityExists(state.baseHandle) then
            local ped = GTA.GetLocalPed()
            local h = GTA.PointerToHandle(ped)
            local px, py, pz = Natives.InvokeV3(N.GET_ENTITY_COORDS, h, true)
            local hash = safeHash("prop_crate_01a")
            
            Natives.InvokeVoid(N.REQUEST_MODEL, hash)
            local t = 0
            while not Natives.InvokeBool(N.HAS_MODEL_LOADED, hash) and t < 50 do
                Script.Yield(10); t = t + 1
            end
            
            if Natives.InvokeBool(N.HAS_MODEL_LOADED, hash) then
                local baseObj = Natives.InvokeInt(N.CREATE_OBJECT, hash, px, py + 2.0, pz, true, true, false)
                if baseObj ~= 0 then
                    Natives.InvokeVoid(N.SET_ENTITY_COLLISION, baseObj, true, true)
                    Natives.InvokeVoid(0x428CA6FAC10A01E2, baseObj, true) 
                    state.baseHandle = baseObj
                    state.baseModelHash = hash
                    state.vBones = {} 
                    state.inputBone = "chassis"
                    state.manualBase = true
                    GUI.AddToast("Builder", "Auto-spawned Crate Base for import.", 3000)
                end
            end
            Natives.InvokeVoid(N.SET_MODEL_NO_LONGER, hash)
        end

        if state.baseHandle == 0 or not entityExists(state.baseHandle) then
            GUI.AddToast("Builder", "Failed to spawn a base canvas.", 3000)
            return
        end

        local added = 0
        for _, att in ipairs(json.attachments) do
            local modelHash = att.entity and att.entity.model
            if modelHash then
                local ox, oy, oz = 0.0, 0.0, 0.0
                if att.data and att.data.offset then
                    ox = tonumber(att.data.offset.x) or 0.0
                    oy = tonumber(att.data.offset.y) or 0.0
                    oz = tonumber(att.data.offset.z) or 0.0
                end

                local rx, ry, rz = 0.0, 0.0, 0.0
                if att.data and att.data.quat then
                    local qx = tonumber(att.data.quat.x) or 0.0
                    local qy = tonumber(att.data.quat.y) or 0.0
                    local qz = tonumber(att.data.quat.z) or 0.0
                    local qw = tonumber(att.data.quat.w) or 1.0

                    local sqw = qw * qw
                    local sqx = qx * qx
                    local sqy = qy * qy
                    local sqz = qz * qz
                    rx = math.deg(math.atan(2.0 * (qx * qw - qy * qz), 1.0 - 2.0 * (sqx + sqy)))
                    ry = math.deg(math.asin(math.max(-1.0, math.min(1.0, 2.0 * (qy * qw + qx * qz)))))
                    rz = math.deg(math.atan(2.0 * (qz * qw - qx * qy), 1.0 - 2.0 * (sqy + sqz)))
                end

                local boneName = state.inputBone
                if att.data and att.data.otherBone then
                    local bIdx = tonumber(att.data.otherBone)
                    if bIdx and bIdx > 0 and state.vBones[bIdx] then
                        boneName = state.vBones[bIdx]
                    end
                end

                Natives.InvokeVoid(N.REQUEST_MODEL, modelHash)
                local t = 0
                while not Natives.InvokeBool(N.HAS_MODEL_LOADED, modelHash) and t < 50 do
                    Script.Yield(10); t = t + 1
                end

                if Natives.InvokeBool(N.HAS_MODEL_LOADED, modelHash) then
                    local px, py, pz = Natives.InvokeV3(N.GET_ENTITY_COORDS, state.baseHandle, true)
                    local h = Natives.InvokeInt(N.CREATE_OBJECT, modelHash, px, py, pz, true, true, false)
                    if h and h ~= 0 then
                        Natives.InvokeVoid(N.SET_ENTITY_COLLISION, h, true, true)
                        
                        local modelStr = tostring(modelHash)
                        local nameFromHash = GTA.GetModelNameFromHash(modelHash)
                        if nameFromHash and nameFromHash ~= "" then
                            modelStr = nameFromHash
                        end

                        local importedFlags = 18562
                        local importedBaseFlags = 66823
                        if att.data and att.data.flags then importedFlags = tonumber(att.data.flags) or 18562 end
                        if att.entity and att.entity.baseFlags then importedBaseFlags = tonumber(att.entity.baseFlags) or 66823 end

                        local pMode = 2 -- Custom
                        if importedFlags == 18562 and importedBaseFlags == 66823 then pMode = 0
                        elseif importedFlags == 802946 and importedBaseFlags == 1073939743 then pMode = 1 end

                        local newAtt = {
                            model = modelStr,
                            bone = boneName,
                            handle = h,
                            x = ox, y = oy, z = oz,
                            rx = rx, ry = ry, rz = rz,
                            scaleX = 1.0, scaleY = 1.0, scaleZ = 1.0,
                            uniformScale = 1.0,
                            physicsMode = pMode,
                            customFlags = importedFlags,
                            customBaseFlags = importedBaseFlags
                        }
                        table.insert(state.attachments, newAtt)
                        state.activeIdx = #state.attachments

                        local bIdx = getBoneIndex(state.baseHandle, boneName)
                        rawAttach(h, bIdx, ox, oy, oz, rx, ry, rz, true)
                        ensureMatrixOffset(h)
                        added = added + 1
                    end
                    Natives.InvokeVoid(N.SET_MODEL_NO_LONGER, modelHash)
                end
            end
        end
        if added > 0 then
            GUI.AddToast("Builder", "Imported " .. added .. " props successfully!", 4000, eToastPos.TOP_RIGHT)
            refreshPreview()
        else
            GUI.AddToast("Builder", "Found no valid props to import.", 3000)
        end
    end)
end

local function applyCreativeState()
    Script.QueueJob(function()
        local ped = GTA.GetLocalPed()
        if not ped then return end
        local h = GTA.PointerToHandle(ped)
        if h == 0 then return end
        local enable = state.noclipEnabled
        Natives.InvokeVoid(N.SET_ENTITY_VISIBLE, h, not enable, false)
        Natives.InvokeVoid(N.SET_ENTITY_COLLISION, h, not enable, false)
        local ok, fc = pcall(FeatureMgr.GetFeatureByName, "Free Cam")
        if ok and fc then 
            fc:SetBoolValue(enable) 
        end
    end)
end

-- ── Main tick feature ─────────────────────────────────────────────────────────
local hoverLoop = FeatureMgr.AddFeature(
    Utils.Joaat("BuilderModePreview"), "Builder Preview",
    eFeatureType.Toggle, "",
    function(f)
        if not f:IsToggled() then 
            return 
        end

        if not state.manualBase then
            local veh = getCanvasVehicle()
            if veh ~= 0 then
                if state.baseHandle ~= veh then
                    state.baseHandle    = veh
                    state.baseModelHash = Natives.InvokeInt(N.GET_ENTITY_MODEL, veh)
                    state.vBones = {}
                    for _, bn in ipairs(BONE_NAMES) do
                        local idx = Natives.InvokeInt(N.GET_ENTITY_BONE_INDEX, veh, bn)
                        if idx and idx ~= -1 then 
                            state.vBones[idx] = bn 
                        end
                    end
                end
            elseif state.baseHandle ~= 0 then
                state.baseHandle = 0
            end
        end

        if state.isTargeting and state.baseHandle ~= 0 then
            Natives.InvokeVoid(N.DRAW_RECT, 0.5, 0.5, 0.003, 0.005, 255, 255, 255, 200, false)
            local cx, cy, cz = getCamPos()
            local crx, _, crz = Natives.InvokeV3(N.GET_CAM_ROT, 2)
            crx = crx or 0.0
            crz = crz or 0.0

            if cx ~= 0.0 then
                local zr = math.rad(crz)
                local xr = math.rad(crx)
                local num = math.abs(math.cos(xr))
                local cv  = { x = -math.sin(zr)*num, y = math.cos(zr)*num, z = math.sin(xr) }
                local minDist = 9999.0
                local bestBone = -1
                local bestPos = nil

                for idx, _ in pairs(state.vBones) do
                    local bx, by, bz = Natives.InvokeV3(N.GET_BONE_WORLD_POS, state.baseHandle, idx)
                    if bx then
                        local w = {x = bx-cx, y = by-cy, z = bz-cz}
                        local dot = w.x*cv.x + w.y*cv.y + w.z*cv.z
                        if dot > 0.5 and dot < 60.0 then
                            local px = cv.x*dot
                            local py = cv.y*dot
                            local pz = cv.z*dot
                            local d  = math.sqrt((w.x-px)^2 + (w.y-py)^2 + (w.z-pz)^2)
                            if d < minDist then
                                minDist = d
                                bestBone = idx
                                bestPos = {x=bx, y=by, z=bz}
                            end
                        end
                    end
                end

                state.hoveredBoneIdx = bestBone
                if bestBone ~= -1 and bestPos and minDist < 2.5 then
                    Natives.InvokeVoid(N.DRAW_LINE, cx, cy, cz, bestPos.x, bestPos.y, bestPos.z, 0, 255, 0, 255)
                    local bName = state.vBones[bestBone] or ("#" .. tostring(bestBone))
                    Natives.InvokeVoid(N.SET_TEXT_COLOUR,   255, 255, 0, 255)
                    Natives.InvokeVoid(N.SET_TEXT_ENTRY,    "STRING")
                    Natives.InvokeVoid(N.ADD_TEXT_COMPONENT, bName)
                    Natives.InvokeVoid(N.DRAW_TEXT_2D,      0.5, 0.45, 0)

                    if Natives.InvokeBool(N.CTRL_JUST_PRESSED, 0, 24) then
                        state.inputBone  = bName
                        state.isTargeting = false
                        pcall(Natives.InvokeVoid, N.PLAY_SOUND_FE, -1, "SELECT", "HUD_FRONTEND_DEFAULT_SOUNDSET", true)
                        GUI.AddToast("Builder", "Bone locked: " .. bName, 2000, eToastPos.TOP_RIGHT)
                    end
                end
            end
        end

        if state.lastHovered ~= state.currentlyHovered then
            state.previewTicket = state.previewTicket + 1
            local currentTicket = state.previewTicket

            if state.previewHandle ~= 0 then
                local old = state.previewHandle
                state.previewHandle = 0
                state.previewScaleX = 1.0
                state.previewScaleY = 1.0
                state.previewScaleZ = 1.0
                Script.QueueJob(function() safeDelete(old) end)
            end
            
            state.lastHovered = state.currentlyHovered

            if state.lastHovered and state.lastHovered ~= "" then
                local capName = state.lastHovered
                Script.QueueJob(function()
                    if not loadModel(capName, currentTicket) then 
                        return 
                    end
                    
                    if state.previewTicket ~= currentTicket then
                        Natives.InvokeVoid(N.SET_MODEL_NO_LONGER, safeHash(capName))
                        return
                    end

                    local sx, sy, sz = 0.0, 0.0, 0.0
                    if entityExists(state.baseHandle) then
                        sx, sy, sz = Natives.InvokeV3(N.GET_ENTITY_COORDS, state.baseHandle, true)
                        sz = (sz or 0) + 2.0
                    else
                        sx, sy, sz = getCamPos()
                    end

                    local hash = safeHash(capName)
                    local handle = Natives.InvokeInt(N.CREATE_OBJECT, hash, sx + 0.0, sy + 0.0, sz + 0.0, true, true, true)

                    if state.previewTicket ~= currentTicket then
                        if handle and handle ~= 0 then 
                            safeDelete(handle) 
                        end
                        Natives.InvokeVoid(N.SET_MODEL_NO_LONGER, hash)
                        return
                    end

                    if handle and handle ~= 0 then
                        Natives.InvokeVoid(N.SET_ENTITY_ALPHA, handle, 170, false)
                        Natives.InvokeVoid(N.SET_ENTITY_COLLISION, handle, false, false)

                        local tsx, tsy, tsz = 1.0, 1.0, 1.0
                        if entityExists(state.baseHandle) then
                            local att = state.attachments[state.activeIdx]
                            local ox, oy, oz, orx, ory, orz = 0.0, 0.0, 0.5, 0.0, 0.0, 0.0
                            if att then
                                ox = att.x
                                oy = att.y
                                oz = att.z
                                orx = att.rx
                                ory = att.ry
                                orz = att.rz
                                tsx = att.scaleX or 1.0
                                tsy = att.scaleY or 1.0
                                tsz = att.scaleZ or 1.0
                            end
                            local boneIdx = getBoneIndex(state.baseHandle, state.inputBone)
                            -- PREVIEW HOLOGRAM: collision false
                            rawAttach(handle, boneIdx, ox, oy, oz, orx, ory, orz, false)
                        end
                        state.previewScaleX = tsx
                        state.previewScaleY = tsy
                        state.previewScaleZ = tsz
                        state.previewHandle = handle
                    else
                        saveToBlacklist(capName)
                    end
                    Natives.InvokeVoid(N.SET_MODEL_NO_LONGER, hash)
                end)
            end
        end

        if state.previewHandle ~= 0 and not entityExists(state.previewHandle) then 
            state.previewHandle = 0 
        end
    end,
    true
)

if hoverLoop then 
    hoverLoop:RegisterCallbackTrigger(eCallbackTrigger.OnTick)
    hoverLoop:SetBoolValue(true) 
end

EventMgr.RegisterHandler(eLuaEvent.ON_UNLOAD, function()
    for _, att in ipairs(state.attachments) do 
        pcall(safeDelete, att.handle) 
    end
    if state.previewHandle ~= 0 then 
        pcall(safeDelete, state.previewHandle) 
    end
    if state.manualBase and Natives.InvokeBool(N.IS_ENTITY_AN_OBJECT, state.baseHandle) then 
        pcall(safeDelete, state.baseHandle) 
    end
    state.attachments = {}
    state.previewHandle = 0
end)

EventMgr.RegisterHandler(eLuaEvent.ON_PRESENT, function()
    if state.matrixOffset and state.matrixOffset ~= 0 then
        local ok, err = pcall(runScaleEnforcer)
        if not ok then 
            pcall(Logger.Log, eLogColor.YELLOW, "Builder", "Enforcer error: " .. tostring(err)) 
        end
    end
end)

-- ── GUI ───────────────────────────────────────────────────────────────────────
EventMgr.RegisterHandler(eLuaEvent.ON_PRESENT, function()
    if not state.isOpen then 
        return 
    end

    ImGui.SetNextWindowSize(500, 750, ImGuiCond.FirstUseEver)
    local open = ImGui.Begin("Creative Builder", true)
    
    if not open then 
        state.isOpen = false
        ImGui.End()
        return 
    end

    local chNoclip
    state.noclipEnabled, chNoclip = ImGui.Checkbox("Creative Freecam & Invisible", state.noclipEnabled)
    if chNoclip then 
        applyCreativeState() 
    end

    ImGui.Separator()

    -- ── Import JSON UI ──
    ImGui.Spacing()
    ImGui.Text("Import / Edit JSON")
    
    ImGui.SetNextItemWidth(180)
    local nim, cim = ImGui.InputText("##importfile", state.importFilename, 256)
    if cim then state.importFilename = nim end
    
    ImGui.SameLine()
    if ImGui.Button("Load into Canvas") then
        importVehicleJSON(state.importFilename)
    end
    
    ImGui.Separator()

    if state.baseHandle ~= 0 then
        ImGui.TextColored(0.3, 1.0, 0.3, 1.0, "Canvas model: " .. string.format("%.0f", state.baseModelHash) .. "  handle: " .. tostring(state.baseHandle))
        if state.manualBase then
            ImGui.SameLine()
            if ImGui.Button("Unlock Base") then
                state.manualBase = false
                state.baseHandle = 0
            end
        end
    else
        ImGui.TextColored(1.0, 0.8, 0.2, 1.0, "No canvas detected. You can spawn a Base Prop to build in the world.")
        
        if ImGui.Button("Spawn World Base (Crate)") then
            local ped = GTA.GetLocalPed()
            local h = GTA.PointerToHandle(ped)
            local px, py, pz = Natives.InvokeV3(N.GET_ENTITY_COORDS, h, true)
            local hash = safeHash("prop_crate_01a")
            
            Script.QueueJob(function()
                Natives.InvokeVoid(N.REQUEST_MODEL, hash)
                for i = 1, 50 do
                    if Natives.InvokeBool(N.HAS_MODEL_LOADED, hash) then 
                        break 
                    end
                    Script.Yield(10)
                end
                
                -- Spawn static (false at end = solid physics base)
                local baseObj = Natives.InvokeInt(N.CREATE_OBJECT, hash, px, py + 2.0, pz, true, true, false)
                if baseObj ~= 0 then
                    -- Force collision ON and freeze in place so it doesn't tip over
                    Natives.InvokeVoid(N.SET_ENTITY_COLLISION, baseObj, true, true)
                    Natives.InvokeVoid(0x428CA6FAC10A01E2, baseObj, true) -- FREEZE_ENTITY_POSITION
                    
                    state.baseHandle = baseObj
                    state.baseModelHash = hash
                    state.vBones = {} 
                    state.inputBone = "chassis"
                    state.manualBase = true
                end
                Natives.InvokeVoid(N.SET_MODEL_NO_LONGER, hash)
            end)
        end
        
        ImGui.SameLine()
        
        if ImGui.Button("Attach to Self (Player)") then
            local ped = GTA.GetLocalPed()
            state.baseHandle = GTA.PointerToHandle(ped)
            state.baseModelHash = Natives.InvokeInt(N.GET_ENTITY_MODEL, state.baseHandle)
            state.vBones = {}
            for i, bn in ipairs(PED_BONES) do 
                state.vBones[i] = bn 
            end
            state.inputBone = "IK_Root"
            state.manualBase = true
        end
        
        ImGui.End()
        return
    end

    ImGui.Spacing()
    ImGui.TextColored(0.5, 0.85, 1.0, 1.0, "Selected Bone:  " .. tostring(state.inputBone))
    
    if not state.isTargeting then
        if ImGui.Button("Point-and-Click Target Bone") then 
            state.isTargeting = true 
        end
    else
        ImGui.TextColored(1.0, 1.0, 0.0, 1.0, "[ TARGETING ] Look at car then Left-Click a bone node")
        if ImGui.Button("Cancel##tgt") then 
            state.isTargeting = false 
        end
    end

    ImGui.Spacing()
    ImGui.Text("Quick-select bone:")
    
    -- Default to the full Vehicle bone list (works for Cars and World Objects)
    local boneList = BONE_NAMES
    
    -- Switch to Ped bones ONLY if we are explicitly attached to a Player
    if Natives.InvokeBool(N.IS_ENTITY_A_PED, state.baseHandle) == true then
        boneList = PED_BONES
    end
    
    local perRow = 5
    for i, bn in ipairs(boneList) do
        local active = (bn == state.inputBone)
        if active then
            ImGui.PushStyleColor(ImGuiCol.Button,        0.10, 0.55, 0.10, 1.0)
            ImGui.PushStyleColor(ImGuiCol.ButtonHovered, 0.18, 0.75, 0.18, 1.0)
        end
        
        if ImGui.Button(bn .. "##bq" .. i) then 
            state.inputBone = bn 
        end
        
        if active then 
            ImGui.PopStyleColor(2) 
        end
        
        if i % perRow ~= 0 and i ~= #boneList then 
            ImGui.SameLine() 
        end
    end

    ImGui.Separator()

    ImGui.Text("Search props:  " .. #state.filteredProps .. " results")
    ImGui.SetNextItemWidth(-1)
    local ns, sc = ImGui.InputText("##psearch", state.searchFilter, 256)
    if sc then 
        state.searchFilter = ns
        filterProps()
        state.currentlyHovered = nil 
    end

    local anyHovered = false
    if ImGui.BeginChild("##proplist", 0, 160, true) then
        local lim = math.min(#state.filteredProps, 600)
        for i = 1, lim do
            local pname = state.filteredProps[i]
            if ImGui.Selectable(pname .. "##sl" .. i, false) then
                local cap = pname
                Script.QueueJob(function()
                    if not entityExists(state.baseHandle) then 
                        return 
                    end
                    
                    if not loadModel(cap) then 
                        GUI.AddToast("Builder", "Model load failed: " .. cap, 3000)
                        return 
                    end

                    local hash = safeHash(cap)
                    local bx, by, bz = Natives.InvokeV3(N.GET_ENTITY_COORDS, state.baseHandle, true)
                    
                    -- The last parameter 'false' forces the prop to spawn static/solid
                    local h = Natives.InvokeInt(N.CREATE_OBJECT, hash, (bx or 0)+0.0, (by or 0)+0.0, (bz or 0)+1.5, true, true, false)

                    if h and h ~= 0 then
                        -- Explicitly enable physics collision for the prop
                        Natives.InvokeVoid(N.SET_ENTITY_COLLISION, h, true, true)
                        
                        local ox = 0.0
                        local oy = 0.0
                        local oz = 0.5
                        local orx = 0.0
                        local ory = 0.0
                        local orz = 0.0
                        local osx = 1.0
                        local osy = 1.0
                        local osz = 1.0
                        
                        local activeAtt = state.attachments[state.activeIdx]
                        if activeAtt then
                            ox = activeAtt.x
                            oy = activeAtt.y
                            oz = activeAtt.z
                            orx = activeAtt.rx
                            ory = activeAtt.ry
                            orz = activeAtt.rz
                            osx = activeAtt.scaleX or 1.0
                            osy = activeAtt.scaleY or 1.0
                            osz = activeAtt.scaleZ or 1.0
                        end

                        local att = {
                            model = cap, 
                            bone = state.inputBone, 
                            handle = h, 
                            x = ox, y = oy, z = oz, 
                            rx = orx, ry = ory, rz = orz, 
                            scaleX = osx, scaleY = osy, scaleZ = osz, 
                            uniformScale = osx,
                            physicsMode = 0, -- 0=Solid, 1=Ghost, 2=Custom
                            customFlags = 18562,
                            customBaseFlags = 66823
                        }
                        
                        table.insert(state.attachments, att)
                        state.activeIdx = #state.attachments

                        updateAttachmentPos(att)
                        ensureMatrixOffset(h)

                        state.previewTicket = state.previewTicket + 1
                        if state.previewHandle ~= 0 then 
                            safeDelete(state.previewHandle)
                            state.previewHandle = 0
                            state.lastHovered = nil 
                        end
                        
                        GUI.AddToast("Builder", "Placed " .. cap .. " on " .. state.inputBone, 2500, eToastPos.TOP_RIGHT)
                    else
                        GUI.AddToast("Builder", "Spawn failed: " .. cap, 3000)
                        saveToBlacklist(cap)
                    end
                    Natives.InvokeVoid(N.SET_MODEL_NO_LONGER, hash)
                end)
            end
            
            if ImGui.IsItemHovered() then 
                anyHovered = true
                state.currentlyHovered = pname 
            end
        end
        ImGui.EndChild()
    end
    
    if not anyHovered then 
        state.currentlyHovered = nil 
    end

    ImGui.Separator()

    if #state.attachments == 0 then
        ImGui.TextColored(0.5, 0.5, 0.5, 1.0, "No props placed yet — pick one above.")
    else
        local total = #state.attachments
        local att   = state.attachments[state.activeIdx]

        ImGui.Text("Props[" .. state.activeIdx .. " / " .. total .. "]")
        ImGui.SameLine()
        
        if ImGui.Button("<<##nav") then 
            state.activeIdx = state.activeIdx - 1
            if state.activeIdx < 1 then 
                state.activeIdx = total 
            end
            refreshPreview() 
        end
        
        ImGui.SameLine()
        
        if ImGui.Button(">>##nav") then 
            state.activeIdx = state.activeIdx + 1
            if state.activeIdx > total then 
                state.activeIdx = 1 
            end
            refreshPreview() 
        end
        
        ImGui.SameLine()
        ImGui.PushStyleColor(ImGuiCol.Button,        0.7, 0.1, 0.1, 1.0)
        ImGui.PushStyleColor(ImGuiCol.ButtonHovered, 0.9, 0.2, 0.2, 1.0)
        
        if ImGui.Button("Delete##del") then
            safeDelete(att.handle)
            table.remove(state.attachments, state.activeIdx)
            if state.activeIdx > #state.attachments then 
                state.activeIdx = math.max(1, #state.attachments) 
            end
            refreshPreview()
            ImGui.PopStyleColor(2)
            ImGui.End()
            return
        end
        ImGui.PopStyleColor(2)

        ImGui.TextColored(0.9, 0.85, 0.3, 1.0, att.model .. "  @  " .. att.bone)

        ImGui.Separator()
        ImGui.Text("Position (Double-click slider or press R to reset)")
        
        -- Increased from 10.0 to 50.0 to allow building far behind the car
        local nx, cx = DrawResettableSlider("X (Lateral)", "x", att.x, -50.0, 50.0, 0.0, "%.4f")
        if cx then 
            att.x = nx 
        end
        
        local ny, cy = DrawResettableSlider("Y (Forward)", "y", att.y, -50.0, 50.0, 0.0, "%.4f")
        if cy then 
            att.y = ny 
        end
        
        local nz, cz = DrawResettableSlider("Z (Up)", "z", att.z, -50.0, 50.0, 0.0, "%.4f")
        if cz then 
            att.z = nz 
        end

        ImGui.Separator()
        ImGui.Text("Rotation")
        
        local nrx, crx = DrawResettableSlider("Pitch (RX)", "rx", att.rx, -180.0, 180.0, 0.0, "%.1f°")
        if crx then 
            att.rx = nrx 
        end
        
        local nry, cry = DrawResettableSlider("Roll  (RY)", "ry", att.ry, -180.0, 180.0, 0.0, "%.1f°")
        if cry then 
            att.ry = nry 
        end
        
        local nrz, crz = DrawResettableSlider("Yaw   (RZ)", "rz", att.rz, -180.0, 180.0, 0.0, "%.1f°")
        if crz then 
            att.rz = nrz 
        end

        if cx or cy or cz or crx or cry or crz then 
            updateAttachmentPos(att)
            refreshPreview() 
        end

        ImGui.Separator()
        ImGui.Text("Scale")

        local moff = state.matrixOffset or 0
        if moff == 0 then
            ImGui.TextColored(1.0, 0.3, 0.3, 1.0, "[Matrix not detected yet — place a prop first]")
        else
            ImGui.TextColored(0.3, 1.0, 0.3, 1.0, "Matrix offset: 0x" .. string.format("%02X", moff))
        end
        
        ImGui.SameLine()
        
        if ImGui.Button("Re-Scan##matscan") then 
            forceRescanMatrix() 
        end

        if not att.scaleX then 
            att.scaleX = att.scale or 1.0 
        end
        if not att.scaleY then 
            att.scaleY = att.scale or 1.0 
        end
        if not att.scaleZ then 
            att.scaleZ = att.scale or 1.0 
        end
        if not att.uniformScale then 
            att.uniformScale = att.scale or 1.0 
        end

        local nUni, cUni = DrawResettableSlider("Uniform Scale", "uni", att.uniformScale, 0.1, 100.0, 1.0, "%.2f")
        if cUni then
            att.uniformScale = nUni
            att.scaleX = nUni
            att.scaleY = nUni
            att.scaleZ = nUni
            att.scale = nUni
            updateAttachmentPos(att)
            refreshPreview()
        end

        ImGui.Spacing()
        ImGui.TextColored(0.6, 0.6, 0.6, 1.0, "Per-Axis  (independent)")

        local nsx, csx = DrawResettableSlider("X Scale (Right)", "sx", att.scaleX, 0.1, 100.0, 1.0, "%.2f")
        if csx then 
            att.scaleX = nsx
            updateAttachmentPos(att)
            refreshPreview() 
        end

        local nsy, csy = DrawResettableSlider("Y Scale (Fwd)", "sy", att.scaleY, 0.1, 100.0, 1.0, "%.2f")
        if csy then 
            att.scaleY = nsy
            updateAttachmentPos(att)
            refreshPreview() 
        end

        local nsz, csz = DrawResettableSlider("Z Scale (Up)", "sz", att.scaleZ, 0.1, 100.0, 1.0, "%.2f")
        if csz then 
            att.scaleZ = nsz
            updateAttachmentPos(att)
            refreshPreview() 
        end
        
        ImGui.Separator()
        ImGui.Text("JSON Export Physics Mode")
        
        if not att.physicsMode then att.physicsMode = 0 end
        if not att.customFlags then att.customFlags = 18562 end
        if not att.customBaseFlags then att.customBaseFlags = 66823 end

        local modes = {"Solid (Recommended)", "Ghost (No Collision)", "Custom / Captured"}
        local nMode, cMode = ImGui.Combo("##phys", att.physicsMode, modes, 3)
        if cMode then att.physicsMode = nMode end

        if att.physicsMode == 2 then
            local nF, cF = ImGui.InputInt("Attach Flags##f", att.customFlags)
            if cF then att.customFlags = nF end
            
            local nbF, cbF = ImGui.InputInt("Base Flags##bf", att.customBaseFlags)
            if cbF then att.customBaseFlags = nbF end

            if ImGui.Button("Capture Flags From Memory") then
                local ptr = GTA.HandleToPointer(att.handle)
                if ptr then
                    local ext = ptr:GetAttachmentExtension()
                    if ext then 
                        att.customFlags = ext.AttachFlags 
                    end
                    att.customBaseFlags = Memory.ReadInt(ptr:GetAddress() + 0x28)
                    GUI.AddToast("Builder", "Captured flags from memory!", 2000, eToastPos.TOP_RIGHT)
                else
                    GUI.AddToast("Builder", "Failed to grab entity pointer.", 3000)
                end
            end
        end

        ImGui.Separator()
        ImGui.Text("Nudge  step: " .. string.format("%.4f", state.nudgeStep))
        ImGui.SameLine()
        
        if ImGui.Button("½##ns") then 
            state.nudgeStep = math.max(0.001, state.nudgeStep * 0.5) 
        end
        ImGui.SameLine()
        if ImGui.Button("×2##ns") then 
            state.nudgeStep = math.min(1.0, state.nudgeStep * 2.0) 
        end

        local s = state.nudgeStep
        if ImGui.Button("-X##nx") then 
            att.x = att.x - s; updateAttachmentPos(att); refreshPreview() 
        end 
        ImGui.SameLine()
        if ImGui.Button("+X##px") then 
            att.x = att.x + s; updateAttachmentPos(att); refreshPreview() 
        end 
        ImGui.SameLine()
        if ImGui.Button("-Y##ny") then 
            att.y = att.y - s; updateAttachmentPos(att); refreshPreview() 
        end 
        ImGui.SameLine()
        if ImGui.Button("+Y##py") then 
            att.y = att.y + s; updateAttachmentPos(att); refreshPreview() 
        end 
        ImGui.SameLine()
        if ImGui.Button("-Z##nz") then 
            att.z = att.z - s; updateAttachmentPos(att); refreshPreview() 
        end 
        ImGui.SameLine()
        if ImGui.Button("+Z##pz") then 
            att.z = att.z + s; updateAttachmentPos(att); refreshPreview() 
        end

        ImGui.Spacing()
        if ImGui.Button("Reassign → " .. tostring(state.inputBone) .. "##ra") then
            att.bone = state.inputBone
            updateAttachmentPos(att)
            refreshPreview()
            GUI.AddToast("Builder", "Reassigned to " .. state.inputBone, 2000)
        end
    end

    ImGui.Separator()

    if ImGui.Button("Export Entity (JSON)") then 
        exportVehicleJSON() 
    end
    
    ImGui.SameLine()
    
    ImGui.PushStyleColor(ImGuiCol.Button,        0.5, 0.1, 0.1, 1.0)
    ImGui.PushStyleColor(ImGuiCol.ButtonHovered, 0.7, 0.2, 0.2, 1.0)
    if ImGui.Button("Clear All") then
        for _, att in ipairs(state.attachments) do 
            pcall(safeDelete, att.handle) 
        end
        state.attachments = {}
        state.activeIdx = 1
        state.previewTicket = state.previewTicket + 1
        
        if state.previewHandle ~= 0 then 
            safeDelete(state.previewHandle)
            state.previewHandle = 0
            state.lastHovered = nil 
        end
        
        if state.manualBase and Natives.InvokeBool(N.IS_ENTITY_AN_OBJECT, state.baseHandle) then
            safeDelete(state.baseHandle)
            state.baseHandle = 0
            state.manualBase = false
        end
        
        GUI.AddToast("Builder", "All attachments cleared.", 2000)
    end
    ImGui.PopStyleColor(2)

    ImGui.End()
end)