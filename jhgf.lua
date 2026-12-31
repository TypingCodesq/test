local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local VirtualInputManager = game:GetService("VirtualInputManager")
local Stats = game:GetService("Stats")
local HttpService = game:GetService("HttpService")
local LP = Players.LocalPlayer

local LOG = {}
local MAX_LOG = 300
local function log(f, ...)
    local m
    if select("#", ...) > 0 then
        local ok, s = pcall(string.format, f, ...)
        m = ok and s or tostring(f)
    else
        m = tostring(f)
    end
    table.insert(LOG, "[" .. string.format("%06.2f", os.clock() % 1000) .. "] " .. m)
    if #LOG > MAX_LOG then table.remove(LOG, 1) end
    pcall(print, "[SAITAMA] " .. m)
end

local FileIO = {}
function FileIO.write(p, c)
    if type(writefile) == "function" then
        local o = pcall(writefile, p, c)
        if o then return true end
    end
    return false
end
function FileIO.read(p)
    if type(isfile) == "function" then
        local o, e = pcall(isfile, p)
        if not (o and e) then return nil end
    end
    if type(readfile) == "function" then
        local o, d = pcall(readfile, p)
        if o then return d end
    end
    return nil
end

local CFG = {
    VERSION = "v20.5-SAFE",
    STATE_DIM = 88,
    HIDDEN = 128,
    ACTION_DIM = 16,
    LR = 3e-4,
    CLIP_EPS = 0.2,
    ENTROPY = 0.02,
    GAMMA = 0.995,
    LAMBDA = 0.95,
    MINIBATCH = 32,
    EPOCHS = 4,
    SAVE_PATH = "tsb_saitama_mobile.json",
    AUTO_SAVE_EVERY = 150,
    DECISION_HZ = 20,
    UI_HZ = 10,
    M1_RANGE = 10.0,
    SKILL_RANGE = 14.0,
    DASH_RANGE = 36.0,
    CD_FRONT_BACK_DASH = 5.0,
    CD_SIDE_DASH = 2.0,
    CD_M1_UNBLOCKABLE = 0.2,
    CD_RAGDOLL = 2.0,
    CD_AWAKENING_DUR = 45.0,
    LOW_HP = 25,
    SPACING_IDEAL = 12.0,
    SPACING_MIN = 6.0,
    SPACING_MAX = 18.0,
    PING_REFRESH = 5.0,
    STUCK_TIME = 1.2,
    ACTIONS = {
        "WALK_FORWARD", "WALK_BACK", "STRAFE_L", "STRAFE_R",
        "M1", "SKILL1_NORMAL_PUNCH", "SKILL2_CONSECUTIVE",
        "SKILL3_SHOVE", "SKILL4_UPPERCUT",
        "DASH_FWD", "DASH_SIDE", "DASH_BACK",
        "BLOCK", "EVADE", "AWAKENING", "WAIT"
    }
}

local function zeros(n) local t = {}; for i = 1, n do t[i] = 0 end; return t end
local function randn() local u = math.random() + 1e-12; return math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * math.random()) end
local function initM(r, c) local s = math.sqrt(2 / c); local m = {}; for i = 1, r do m[i] = {}; for j = 1, c do m[i][j] = randn() * s end end; return m end
local function matvec(m, v) local o = {}; for i = 1, #m do local s = 0; local row = m[i]; for j = 1, #v do s = s + (row[j] or 0) * (v[j] or 0) end; o[i] = s end; return o end
local function addvec(a, b) local o = {}; for i = 1, #a do o[i] = (a[i] or 0) + (b[i] or 0) end; return o end
local function relu(v) local o = {}; for i = 1, #v do local x = v[i] or 0; o[i] = x > 0 and x or 0 end; return o end
local function softmax(l) local m = l[1] or 0; for i = 2, #l do if (l[i] or 0) > m then m = l[i] end end; local e, s = {}, 0; for i = 1, #l do e[i] = math.exp((l[i] or 0) - m); s = s + e[i] end; for i = 1, #l do e[i] = e[i] / s end; return e end
local function entropy(p) local e = 0; for i = 1, #p do e = e - p[i] * math.log(p[i] + 1e-12) end; return e end
local function clip(x, lo, hi) x = (type(x) == "number") and x or lo; if x < lo then return lo elseif x > hi then return hi else return x end end
local function num(x, d) if type(x) == "number" and x == x then return x end; if type(d) == "number" then return d end; return 0 end
local function sample_masked(probs, mask) local total = 0; for i = 1, #probs do if mask[i] == 1 then total = total + probs[i] end end; if total < 1e-12 then for i = 1, #mask do if mask[i] == 1 then return i end end; return 1 end; local r, acc = math.random() * total, 0; for i = 1, #probs do if mask[i] == 1 then acc = acc + probs[i]; if r <= acc then return i end end end; for i = #probs, 1, -1 do if mask[i] == 1 then return i end end; return 1 end

local Network = {}
Network.__index = Network
function Network.new(sd, h, ad)
    local s = setmetatable({}, Network)
    s.pW1 = initM(h, sd); s.pb1 = zeros(h)
    s.pW2 = initM(h, h); s.pb2 = zeros(h)
    s.pW3 = initM(ad, h); s.pb3 = zeros(ad)
    s.vW1 = initM(h, sd); s.vb1 = zeros(h)
    s.vW2 = initM(h, h); s.vb2 = zeros(h)
    s.vW3 = initM(1, h); s.vb3 = zeros(1)
    s.am = {}; s.av = {}; s.t = 0
    return s
end
function Network:forward_policy(x)
    local z1 = addvec(matvec(self.pW1, x), self.pb1); local h1 = relu(z1)
    local z2 = addvec(matvec(self.pW2, h1), self.pb2); local h2 = relu(z2)
    local lo = addvec(matvec(self.pW3, h2), self.pb3)
    return softmax(lo), {x = x, z1 = z1, h1 = h1, z2 = z2, h2 = h2}
end
function Network:forward_value(x)
    local z1 = addvec(matvec(self.vW1, x), self.vb1); local h1 = relu(z1)
    local z2 = addvec(matvec(self.vW2, h1), self.vb2); local h2 = relu(z2)
    return (matvec(self.vW3, h2)[1] or 0) + (self.vb3[1] or 0), {x = x, z1 = z1, h1 = h1, z2 = z2, h2 = h2}
end
function Network:backprop_policy(cache, dlogits)
    local x, z1, h1, z2, h2 = cache.x, cache.z1, cache.h1, cache.z2, cache.h2
    local g = {pW3 = {}, pb3 = {}}
    for i = 1, #dlogits do g.pW3[i] = {}; local dl = dlogits[i] or 0; for j = 1, #h2 do g.pW3[i][j] = dl * h2[j] end; g.pb3[i] = dl end
    local dh2 = zeros(#h2); for j = 1, #h2 do local s = 0; for i = 1, #dlogits do s = s + self.pW3[i][j] * (dlogits[i] or 0) end; dh2[j] = s end
    local dz2 = zeros(#z2); for j = 1, #z2 do dz2[j] = z2[j] > 0 and dh2[j] or 0 end
    g.pW2, g.pb2 = {}, {}
    for i = 1, #dz2 do g.pW2[i] = {}; local d = dz2[i]; for j = 1, #h1 do g.pW2[i][j] = d * h1[j] end; g.pb2[i] = d end
    local dh1 = zeros(#h1); for j = 1, #h1 do local s = 0; for i = 1, #dz2 do s = s + self.pW2[i][j] * dz2[i] end; dh1[j] = s end
    local dz1 = zeros(#z1); for j = 1, #z1 do dz1[j] = z1[j] > 0 and dh1[j] or 0 end
    g.pW1, g.pb1 = {}, {}
    for i = 1, #dz1 do g.pW1[i] = {}; local d = dz1[i]; for j = 1, #x do g.pW1[i][j] = d * x[j] end; g.pb1[i] = d end
    return g
end
function Network:backprop_value(cache, dvalue)
    local x, z1, h1, z2, h2 = cache.x, cache.z1, cache.h1, cache.z2, cache.h2
    local g = {vW3 = {}, vb3 = {dvalue}}
    g.vW3[1] = {}; for j = 1, #h2 do g.vW3[1][j] = dvalue * h2[j] end
    local dh2 = zeros(#h2); for j = 1, #h2 do dh2[j] = self.vW3[1][j] * dvalue end
    local dz2 = zeros(#z2); for j = 1, #z2 do dz2[j] = z2[j] > 0 and dh2[j] or 0 end
    g.vW2, g.vb2 = {}, {}
    for i = 1, #dz2 do g.vW2[i] = {}; local d = dz2[i]; for j = 1, #h1 do g.vW2[i][j] = d * h1[j] end; g.vb2[i] = d end
    local dh1 = zeros(#h1); for j = 1, #h1 do local s = 0; for i = 1, #dz2 do s = s + self.vW2[i][j] * dz2[i] end; dh1[j] = s end
    local dz1 = zeros(#z1); for j = 1, #z1 do dz1[j] = z1[j] > 0 and dh1[j] or 0 end
    g.vW1, g.vb1 = {}, {}
    for i = 1, #dz1 do g.vW1[i] = {}; local d = dz1[i]; for j = 1, #x do g.vW1[i][j] = d * x[j] end; g.vb1[i] = d end
    return g
end
function Network:adam_step(grads, lr)
    self.t = self.t + 1
    local b1, b2, eps = 0.9, 0.999, 1e-8
    local bc1, bc2 = 1 - b1 ^ self.t, 1 - b2 ^ self.t
    local function upd(name, param)
        local g = grads[name]; if not g then return end
        local m = self.am[name] or {}; local v = self.av[name] or {}
        self.am[name] = m; self.av[name] = v
        if type(param[1]) == "number" then
            for i = 1, #param do
                local gi = g[i] or 0
                m[i] = (m[i] or 0) * b1 + (1 - b1) * gi
                v[i] = (v[i] or 0) * b2 + (1 - b2) * gi * gi
                param[i] = param[i] - lr * (m[i] / bc1) / (math.sqrt(v[i] / bc2) + eps)
            end
        else
            for i = 1, #param do
                m[i] = m[i] or {}; v[i] = v[i] or {}
                local pi = param[i]; local mi = m[i]; local vi = v[i]; local gi = g[i] or {}
                for j = 1, #pi do
                    local gij = gi[j] or 0
                    mi[j] = (mi[j] or 0) * b1 + (1 - b1) * gij
                    vi[j] = (vi[j] or 0) * b2 + (1 - b2) * gij * gij
                    pi[j] = pi[j] - lr * (mi[j] / bc1) / (math.sqrt(vi[j] / bc2) + eps)
                end
            end
        end
    end
    for _, n in ipairs({"pW1", "pb1", "pW2", "pb2", "pW3", "pb3", "vW1", "vb1", "vW2", "vb2", "vW3", "vb3"}) do
        upd(n, self[n])
    end
end
function Network:ppo_update_yielding(transitions, cfg)
    local n = #transitions
    if n < 4 then return 0 end
    local adv, ret = zeros(n), zeros(n)
    local gae = 0
    for i = n, 1, -1 do
        local tr = transitions[i]
        local nv = tr.done and 0 or (tr.v_next or 0)
        local dl = (tr.r or 0) + cfg.GAMMA * nv - (tr.v_old or 0)
        gae = dl + cfg.GAMMA * cfg.LAMBDA * (tr.done and 0 or gae)
        adv[i] = gae; ret[i] = gae + (tr.v_old or 0)
    end
    local mean = 0; for i = 1, n do mean = mean + adv[i] end; mean = mean / n
    local var = 0; for i = 1, n do var = var + (adv[i] - mean) ^ 2 end; var = var / n
    local std = math.sqrt(var + 1e-8)
    for i = 1, n do adv[i] = (adv[i] - mean) / std end
    local kl_sum = 0
    for _ = 1, cfg.EPOCHS do
        local idx = {}; for i = 1, n do idx[i] = i end
        for i = n, 2, -1 do local j = math.random(1, i); idx[i], idx[j] = idx[j], idx[i] end
        for start = 1, n, cfg.MINIBATCH do
            local stop = math.min(start + cfg.MINIBATCH - 1, n)
            local accum = {}; local bs = stop - start + 1
            for k = start, stop do
                local ii = idx[k]; local tr = transitions[ii]
                local probs, pc = self:forward_policy(tr.s)
                local v, vc = self:forward_value(tr.s)
                local pnew = (probs[tr.a] or 1e-12) + 1e-12
                local logp_new = math.log(pnew)
                local ratio = math.exp(logp_new - (tr.logp_old or 0))
                local a = adv[ii]
                local unc = ratio * a
                local clp = clip(ratio, 1 - cfg.CLIP_EPS, 1 + cfg.CLIP_EPS) * a
                kl_sum = kl_sum + ((tr.logp_old or 0) - logp_new)
                local clipped_out = unc > clp
                local dlogits = {}
                if clipped_out then for t = 1, #probs do dlogits[t] = 0 end
                else for t = 1, #probs do dlogits[t] = a * ratio * (probs[t] - (t == tr.a and 1 or 0)) end end
                local H = entropy(probs)
                for t = 1, #probs do dlogits[t] = dlogits[t] + cfg.ENTROPY * probs[t] * (math.log(probs[t] + 1e-12) + H) end
                local gp = self:backprop_policy(pc, dlogits)
                local gv = self:backprop_value(vc, v - ret[ii])
                local function acc(name, grad)
                    accum[name] = accum[name] or {}
                    if type(grad[1]) == "number" then
                        for i = 1, #grad do accum[name][i] = (accum[name][i] or 0) + (grad[i] or 0) end
                    else
                        for i = 1, #grad do
                            accum[name][i] = accum[name][i] or {}
                            local gi = grad[i] or {}
                            for j = 1, #gi do accum[name][i][j] = (accum[name][i][j] or 0) + (gi[j] or 0) end
                        end
                    end
                end
                for kk, vv in pairs(gp) do acc(kk, vv) end
                for kk, vv in pairs(gv) do acc(kk, vv) end
            end
            for kk, vv in pairs(accum) do
                if type(vv[1]) == "number" then for i = 1, #vv do vv[i] = vv[i] / bs end
                else for i = 1, #vv do for j = 1, #vv[i] do vv[i][j] = vv[i][j] / bs end end end
            end
            self:adam_step(accum, cfg.LR)
            RunService.Heartbeat:Wait()
        end
    end
    return kl_sum / (n * cfg.EPOCHS)
end
function Network:to_table()
    return {pW1 = self.pW1, pb1 = self.pb1, pW2 = self.pW2, pb2 = self.pb2, pW3 = self.pW3, pb3 = self.pb3, vW1 = self.vW1, vb1 = self.vb1, vW2 = self.vW2, vb2 = self.vb2, vW3 = self.vW3, vb3 = self.vb3}
end
function Network:from_table(t)
    if type(t) ~= "table" then return false end
    local keys = {"pW1", "pb1", "pW2", "pb2", "pW3", "pb3", "vW1", "vb1", "vW2", "vb2", "vW3", "vb3"}
    for _, k in ipairs(keys) do if t[k] == nil then return false end end
    for _, k in ipairs(keys) do self[k] = t[k] end
    return true
end

local Ping = {}
Ping.__index = Ping
function Ping.new() return setmetatable({value_ms = 32, comp = 0.016, last = 0}, Ping) end
function Ping:refresh()
    local now = tick()
    if now - self.last < CFG.PING_REFRESH then return self end
    self.last = now
    local ok, v = pcall(function() return Stats.Network.ServerStatsItem["Data Ping"]:GetValue() end)
    if ok and type(v) == "number" then self.value_ms = v end
    self.comp = clip((self.value_ms * 0.5) / 1000, 0.05, 0.20)
    return self
end

local Perception = {}
Perception.__index = Perception
function Perception.new(ping)
    return setmetatable({
        ping = ping,
        self_cd = {m1 = 0, skill1 = 0, skill2 = 0, skill3 = 0, skill4 = 0, dash = 0, side_dash = 0, evade = 0, wall_combo = 0, awakening = 0},
        opp_cd = {dash = 0, side_dash = 0, evade = 0},
        opp_vel = Vector3.zero, opp_prev = nil, rag_until = 0, _opp_rag_prev = false,
        last = os.clock(), lock = nil, wall_cache = false, wall_check_counter = 0,
        opp_parts = nil, my_parts = nil, opp_player = nil,
        opp_history = {}, opp_aggression = 0, opp_attack_count = 0,
        my_prev_pos = nil, my_stuck_t = 0,
        opp_last_action = "IDLE", opp_last_action_t = 0,
        opp_m1_press_t = 0, opp_dash_t = 0, opp_endlags_t = 0,
        opp_in_endlags = false, opp_last_hp = 100, opp_hp_drop_t = 0,
        opp_recovery_t = 0, opp_is_ragdoll = false,
        my_last_hp = 100, my_hits_taken = 0, my_attacks_landed = 0,
        serious_mode = false, serious_mode_t = 0,
    }, Perception)
end
function Perception:cache_parts()
    local mychar = LP.Character
    if mychar then
        local hrp = mychar:FindFirstChild("HumanoidRootPart")
        local hum = mychar:FindFirstChildOfClass("Humanoid")
        self.my_parts = {hrp = hrp, hum = hum, char = mychar}
    else self.my_parts = nil end
    local oplt = nil
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and p.Character then
            local hrp = p.Character:FindFirstChild("HumanoidRootPart")
            local hum = p.Character:FindFirstChildOfClass("Humanoid")
            if hrp and hum and hum.Health > 0 then
                oplt = p; self.opp_parts = {hrp = hrp, hum = hum, char = p.Character}; break
            end
        end
    end
    if not oplt then self.opp_parts = nil end
    self.opp_player = oplt
end
function Perception:tick()
    local now = os.clock(); local dt = now - self.last; self.last = now
    self.ping:refresh()
    for k, v in pairs(self.self_cd) do self.self_cd[k] = math.max(0, (v or 0) - dt) end
    for k, v in pairs(self.opp_cd) do self.opp_cd[k] = math.max(0, (v or 0) - dt) end
    self:cache_parts()
    local mp = self.my_parts; local op = self.opp_parts
    local myhrp = mp and mp.hrp; local myhum = mp and mp.hum
    local mypos = (myhrp and myhrp.Position) or Vector3.zero
    local myhp = (myhum and myhum.Health) or 100
    local myrag = myhum and (myhum.PlatformStand or myhum.Sit) or false
    local myvel = (myhrp and myhrp.AssemblyLinearVelocity) or Vector3.zero
    local ophrp = op and op.hrp; local ophum = op and op.hum
    local opppos = (ophrp and ophrp.Position) or Vector3.zero
    local opphp = (ophum and ophum.Health) or 100
    local opprag = ophum and (ophum.PlatformStand or ophum.Sit) or false
    local oppvel = (ophrp and ophrp.AssemblyLinearVelocity) or Vector3.zero
    if self.opp_prev then self.opp_vel = (opppos - self.opp_prev) / math.max(dt, 1e-3) end
    self.opp_prev = opppos
    if opphp < self.opp_last_hp then self.opp_hp_drop_t = now end
    self.opp_last_hp = opphp; self.opp_is_ragdoll = opprag
    local opp_to_me = (mypos - opppos); if opp_to_me.Magnitude > 0.1 then opp_to_me = opp_to_me.Unit end
    local opp_vel_dir = self.opp_vel.Magnitude > 1 and self.opp_vel.Unit or Vector3.zero
    local opp_charging = opp_vel_dir:Dot(opp_to_me) > 0.5 and self.opp_vel.Magnitude > 8
    local opp_high_speed = self.opp_vel.Magnitude > 55
    local opp_in_air = ophrp and ophrp.Position.Y > mypos.Y + 3
    if self.opp_vel.Magnitude < 3 and opp_in_air then self.opp_in_endlags = true; self.opp_endlags_t = now
    elseif self.opp_vel.Magnitude > 8 then self.opp_in_endlags = false end
    if self.opp_last_action == "M1" and now - self.opp_last_action_t < 0.6 then self.opp_recovery_t = now end
    if opp_charging or (self.opp_vel.Magnitude > 15 and not opp_high_speed) then
        self.opp_last_action = "M1"; self.opp_last_action_t = now; self.opp_m1_press_t = now
    elseif opp_high_speed then
        self.opp_last_action = "DASH"; self.opp_last_action_t = now; self.opp_dash_t = now
    end
    if opprag and not self._opp_rag_prev then self.rag_until = os.clock() + CFG.CD_RAGDOLL; self.opp_cd.evade = CFG.CD_RAGDOLL end
    self._opp_rag_prev = opprag
    if opp_charging then self.opp_attack_count = (self.opp_attack_count or 0) + 1; table.insert(self.opp_history, {t = now, kind = "charge"}); if #self.opp_history > 20 then table.remove(self.opp_history, 1) end end
    local recent = 0; for _, h in ipairs(self.opp_history) do if now - h.t < 3.0 then recent = recent + 1 end end
    self.opp_aggression = clip(recent / 5, 0, 1)
    if myhp < self.my_last_hp then self.my_hits_taken = self.my_hits_taken + 1 end
    self.my_last_hp = myhp
    local pred = ophrp and (ophrp.Position + oppvel * self.ping.comp) or Vector3.zero
    local delta = pred - mypos; local dist = delta.Magnitude
    local flat = Vector3.new(delta.X, 0, delta.Z); local flat_dist = flat.Magnitude
    local unit = flat_dist > 0 and flat / flat_dist or Vector3.new(0, 0, -1)
    local mylook = (myhrp and myhrp.CFrame.LookVector) or Vector3.new(0, 0, -1)
    local lf = Vector3.new(mylook.X, 0, mylook.Z); if lf.Magnitude > 0 then lf = lf.Unit end
    local bearing = math.atan2(lf:Cross(unit).Y, unit:Dot(lf))
    self.wall_check_counter = self.wall_check_counter + 1
    if self.wall_check_counter >= 3 then
        self.wall_check_counter = 0; local wall = false
        if myhrp and flat_dist > 0.1 then
            local ray = Ray.new(mypos, unit * (math.min(flat_dist, 8) + 2))
            local hit = workspace:FindPartOnRay(ray, mp.char)
            if hit and hit:IsA("BasePart") and hit.Size.Magnitude > 5 then wall = true end
        end
        self.wall_cache = wall
    end
    if self.my_prev_pos then
        local moved = (mypos - self.my_prev_pos).Magnitude
        if moved < 0.3 and myvel.Magnitude < 1.5 then self.my_stuck_t = self.my_stuck_t + dt else self.my_stuck_t = 0 end
    end
    self.my_prev_pos = mypos
    local is_stuck = self.my_stuck_t > CFG.STUCK_TIME
    self.lock = {
        target = self.opp_player, mypos = mypos, opppos = opppos, pred = pred,
        dist = dist, flat_dist = flat_dist, myhp = myhp, opphp = opphp,
        myrag = myrag, opprag = opprag, myvel = myvel, oppvel = oppvel,
        bearing = bearing, ping_ms = self.ping.value_ms, proc_ms = dt * 1000,
        opp_rag_left = math.max(0, (self.rag_until or 0) - os.clock()),
        myhrp = myhrp, ophrp = ophrp, myhum = myhum,
        wall_near = self.wall_cache, is_stuck = is_stuck,
        opp_aggression = self.opp_aggression, opp_charging = opp_charging,
        opp_attack_count = self.opp_attack_count, my_look_dir = lf,
        opp_last_action = self.opp_last_action, opp_last_action_t = self.opp_last_action_t,
        opp_high_speed = opp_high_speed, opp_in_endlags = self.opp_in_endlags,
        opp_endlags_t = self.opp_endlags_t, opp_m1_press_t = self.opp_m1_press_t,
        opp_dash_t = self.opp_dash_t, opp_recovery_t = self.opp_recovery_t,
        opp_hp_drop_t = self.opp_hp_drop_t, my_hits_taken = self.my_hits_taken,
        my_attacks_landed = self.my_attacks_landed, opp_is_ragdoll = self.opp_is_ragdoll,
        serious_mode = self.serious_mode,
    }
    return self.lock
end

local function relational(lock, cfg)
    local d = num(lock.flat_dist, 999)
    local pressure = clip(1 - d / 45, 0, 1)
    local in_m1 = d <= cfg.M1_RANGE
    local in_skill = d <= cfg.SKILL_RANGE
    local in_dash = d <= cfg.DASH_RANGE and d > cfg.M1_RANGE
    local in_ideal = d >= cfg.SPACING_MIN and d <= cfg.SPACING_MAX
    local opp_vel_mag = num(lock.oppvel and lock.oppvel.Magnitude, 0)
    return {
        Drive = clip(0.6 * pressure + (in_m1 and 0.4 or 0), 0, 1),
        Vuln = clip((lock.myrag and 0.8 or 0) + (num(lock.myhp, 100) < cfg.LOW_HP and 0.4 or 0), 0, 1),
        PunishOp = clip((lock.opprag and 0.7 or 0) + (opp_vel_mag < 5 and 0.3 or 0), 0, 1),
        Window = (in_m1 and not lock.opprag) and 1 or 0,
        _in_m1 = in_m1, _in_skill = in_skill, _in_dash = in_dash, _in_ideal = in_ideal,
        _wall_near = lock.wall_near and true or false,
        _is_stuck = lock.is_stuck and true or false,
        _opp_aggression = num(lock.opp_aggression, 0),
        _opp_charging = lock.opp_charging and true or false,
    }
end
local function emotion(prev, rel, lock)
    local function sm(o, t, a) o = num(o, 0); t = num(t, 0); a = num(a, 0.1); return o + (t - o) * a end
    local myhp = num(lock.myhp, 100); local opphp = num(lock.opphp, 100)
    local hr = myhp / math.max(opphp, 1)
    local st = clip(0.5 + 0.4 * (hr - 1) + 0.2 * num(rel.Window, 0), 0, 1)
    local ar = clip(num(rel.Drive, 0) * 0.8 + num(rel.Window, 0) * 0.4, 0, 1)
    local cf = clip(0.5 + 0.4 * (myhp - opphp) / 100, 0, 1)
    local ag = clip(num(rel.Drive, 0) * 0.9 + (rel._in_m1 and 0.3 or 0), 0, 1)
    local ca = clip(num(rel.Vuln, 0) * 0.6 + (opphp > myhp and 0.3 or 0), 0, 1)
    local fr = clip((1 - cf) * 0.4, 0, 1)
    local fl = clip(num(prev.Flow, 0) + ar - ca * 0.5, 0, 1)
    return {
        Arousal = sm(prev.Arousal, ar, 0.15), Confid = sm(prev.Confid, cf, 0.10),
        Aggr = sm(prev.Aggr, ag, 0.15), Caution = sm(prev.Caution, ca, 0.15),
        Frust = sm(prev.Frust, fr, 0.10), Flow = sm(prev.Flow, fl, 0.10),
        Style = sm(num(prev.Style, 0.5), st, 0.12),
    }
end
local function encode(lock, rel, emo, ping_ms, cfg)
    local v = {}; local function p(x) v[#v + 1] = num(x, 0) end; local now = os.clock()
    p(clip(num(lock.dist, 999) / 100, 0, 1)); p(clip(num(lock.myhp, 100) / 100, 0, 1)); p(clip(num(lock.opphp, 100) / 100, 0, 1))
    p(lock.myrag and 1 or 0); p(lock.opprag and 1 or 0)
    p(clip(num(lock.myvel and lock.myvel.Magnitude, 0) / 50, 0, 1)); p(clip(num(lock.oppvel and lock.oppvel.Magnitude, 0) / 50, 0, 1))
    p(clip(num(lock.bearing, 0) / math.pi, -1, 1))
    p(rel.Drive); p(rel.Vuln); p(rel.PunishOp); p(rel.Window)
    p(emo.Arousal); p(emo.Confid); p(emo.Aggr); p(emo.Caution); p(emo.Frust); p(emo.Flow); p(emo.Style)
    p(rel._in_m1 and 1 or 0); p(rel._in_skill and 1 or 0); p(rel._in_dash and 1 or 0); p(rel._in_ideal and 1 or 0)
    p(num(lock.myhp, 100) < cfg.LOW_HP and 1 or 0); p(clip(num(ping_ms, 32) / 200, 0, 1))
    p(clip(num(lock.opp_rag_left, 0) / cfg.CD_RAGDOLL, 0, 1)); p(rel._wall_near and 1 or 0)
    p(clip(num(lock.opp_aggression, 0), 0, 1)); p(lock.opp_charging and 1 or 0)
    p(clip(num(lock.opp_attack_count, 0) / 20, 0, 1)); p(rel._is_stuck and 1 or 0)
    p(clip(num(lock.dist, 999) / cfg.M1_RANGE, 0, 3) / 3)
    p(clip(cfg.SPACING_IDEAL - math.abs(num(lock.dist, 999) - cfg.SPACING_IDEAL), 0, 1))
    p(lock.opp_high_speed and 1 or 0); p(lock.opp_in_endlags and 1 or 0)
    p(clip((now - num(lock.opp_m1_press_t, 0)) / 0.5, 0, 1)); p(clip((now - num(lock.opp_dash_t, 0)) / 0.5, 0, 1))
    p(clip((now - num(lock.opp_recovery_t, 0)) / 1.0, 0, 1))
    p(lock.opp_last_action == "DASH" and 1 or 0); p(lock.opp_last_action == "M1" and 1 or 0)
    p(clip((now - num(lock.opp_hp_drop_t, 0)) / 1.0, 0, 1))
    p(lock.opp_is_ragdoll and 1 or 0); p(lock.serious_mode and 1 or 0)
    p(clip(num(lock.my_hits_taken, 0) / 10, 0, 1)); p(clip(num(lock.my_attacks_landed, 0) / 20, 0, 1))
    p(perc.self_cd.m1 <= 0 and 1 or 0); p(clip(num(perc.self_cd.skill1, 0) / 1.0, 0, 1))
    p(clip(num(perc.self_cd.skill2, 0) / 2.0, 0, 1)); p(clip(num(perc.self_cd.skill3, 0) / 3.0, 0, 1))
    p(clip(num(perc.self_cd.skill4, 0) / 4.0, 0, 1)); p(clip(num(perc.self_cd.dash, 0) / cfg.CD_FRONT_BACK_DASH, 0, 1))
    p(clip(num(perc.self_cd.side_dash, 0) / cfg.CD_SIDE_DASH, 0, 1))
    p(clip(num(perc.self_cd.wall_combo, 0) / 5.0, 0, 1))
    p(clip(num(perc.self_cd.awakening, 0) / cfg.CD_AWAKENING_DUR, 0, 1))
    while #v < cfg.STATE_DIM do p(0) end
    while #v > cfg.STATE_DIM do table.remove(v) end
    return v
end

local KEY = {
    W = Enum.KeyCode.W, S = Enum.KeyCode.S, A = Enum.KeyCode.A, D = Enum.KeyCode.D,
    Q = Enum.KeyCode.Q, F = Enum.KeyCode.F, SPACE = Enum.KeyCode.Space,
    G = Enum.KeyCode.G, E = Enum.KeyCode.E, R = Enum.KeyCode.R, T = Enum.KeyCode.T,
    Y = Enum.KeyCode.Y, H = Enum.KeyCode.H,
}

local VirtualInput = {}
VirtualInput.__index = VirtualInput

local function sendKey(kc, down)
    pcall(function() VirtualInputManager:SendKeyEvent(down, kc, false, game) end)
end

local function sendClick(down)
    if down then
        if type(mouse1press) == "function" then pcall(mouse1press); return end
        pcall(function()
            local vp = workspace.CurrentCamera.ViewportSize
            VirtualInputManager:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, true, false, 0)
        end)
    else
        if type(mouse1release) == "function" then pcall(mouse1release); return end
        pcall(function()
            local vp = workspace.CurrentCamera.ViewportSize
            VirtualInputManager:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, false, false, 0)
        end)
    end
end

function VirtualInput.new()
    return setmetatable({active = {}, dir_until = 0, block_until = 0}, VirtualInput)
end
function VirtualInput:hold(kc, on)
    if self.active[kc] == on then return end
    self.active[kc] = on
    sendKey(kc, on)
end
function VirtualInput:tap(kc, dur)
    dur = dur or 0.05
    sendKey(kc, true)
    task.delay(dur, function() sendKey(kc, false) end)
end
function VirtualInput:click(dur)
    dur = dur or 0.08
    sendClick(true)
    task.delay(dur, function() sendClick(false) end)
end
function VirtualInput:release_dirs()
    self:hold(KEY.W, false); self:hold(KEY.S, false)
    self:hold(KEY.A, false); self:hold(KEY.D, false)
    self.dir_until = 0
end
function VirtualInput:release_block()
    self:hold(KEY.F, false); self.block_until = 0
end
function VirtualInput:release_all()
    self:release_dirs(); self:release_block()
end
function VirtualInput:face_opponent(lock)
    if not lock or not lock.myhrp or not lock.ophrp then return end
    local myhum = lock.myhrp.Parent and lock.myhrp.Parent:FindFirstChildOfClass("Humanoid")
    if myhum then pcall(function() myhum:MoveTo(lock.ophrp.Position) end) end
end
function VirtualInput:execute(action, lock)
    local now = os.clock()
    if action == "WALK_FORWARD" then self:release_block(); self:release_dirs(); self:hold(KEY.W, true); self.dir_until = now + 0.20; return end
    if action == "WALK_BACK" then self:release_block(); self:release_dirs(); self:hold(KEY.S, true); self.dir_until = now + 0.25; return end
    if action == "STRAFE_L" then self:release_block(); self:release_dirs(); self:hold(KEY.A, true); self.dir_until = now + 0.20; return end
    if action == "STRAFE_R" then self:release_block(); self:release_dirs(); self:hold(KEY.D, true); self.dir_until = now + 0.20; return end
    if action == "DASH_FWD" then self:release_dirs(); self:hold(KEY.W, true); self:tap(KEY.Q, 0.04); self.dir_until = now + 0.15; return end
    if action == "DASH_BACK" then self:release_dirs(); self:hold(KEY.S, true); self:tap(KEY.Q, 0.04); self.dir_until = now + 0.15; return end
    if action == "DASH_SIDE" then self:release_dirs(); local dir = math.random() < 0.5 and KEY.A or KEY.D; self:hold(dir, true); self:tap(KEY.Q, 0.04); self.dir_until = now + 0.15; return end
    self:release_dirs()
    if action == "M1" then self:click(0.06)
    elseif action == "SKILL1_NORMAL_PUNCH" then self:tap(KEY.E, 0.05)
    elseif action == "SKILL2_CONSECUTIVE" then self:tap(KEY.R, 0.05)
    elseif action == "SKILL3_SHOVE" then self:tap(KEY.T, 0.05)
    elseif action == "SKILL4_UPPERCUT" then self:tap(KEY.Y, 0.05)
    elseif action == "BLOCK" then self:hold(KEY.F, true); self.block_until = now + 0.15
    elseif action == "EVADE" then self:tap(KEY.SPACE, 0.04)
    elseif action == "AWAKENING" then self:tap(KEY.H, 0.05)
    else self:release_block() end
end
function VirtualInput:housekeep()
    local now = os.clock()
    if self.dir_until > 0 and now >= self.dir_until then self:release_dirs() end
    if self.block_until > 0 and now >= self.block_until then self:release_block() end
end

local STATE = {
    paused = true, auto = true, step = 0, reward_acc = 0, kl = 0, entropy = 0,
    last_act = "WAIT", loaded_from_disk = false, last_evade_t = 0, last_dash_t = 0,
    last_block_t = 0, reaction_mode = false, m1_attempts = 0, m1_damage_events = 0,
    last_attack_t = 0, last_attack_type = "", last_hit_taken_t = 0, unstuck_t = 0,
    combo_counter = 0, last_combo_t = 0, serious_mode = false, serious_mode_t = 0,
}

local function reward_from(prev, cur, action, style, cfg)
    if not prev or not cur then return 0, 0 end
    local dmg_dealt_raw = num(prev.opphp, 100) - num(cur.opphp, 100)
    local dmg_taken = num(prev.myhp, 100) - num(cur.myhp, 100)
    local now = os.clock()
    local bot_attacked = (now - STATE.last_attack_t) < 0.5
    local in_range = num(prev.flat_dist, 999) <= cfg.SKILL_RANGE
    local dmg_dealt = (bot_attacked and in_range) and dmg_dealt_raw or 0
    local r = dmg_dealt * 3.5 - dmg_taken * 1.5
    local prev_dist = num(prev.flat_dist, 999)
    local cur_dist = num(cur.flat_dist, 999)
    local closing = prev_dist - cur_dist
    if prev_dist > cfg.M1_RANGE and closing > 0 then r = r + closing * 0.15 end
    if prev_dist > cfg.M1_RANGE and closing < -5 then r = r - 0.20 end
    if prev_dist <= cfg.M1_RANGE and cur_dist > cfg.M1_RANGE + 3 then r = r - 0.40 end
    if prev_dist > cfg.M1_RANGE and action == "WALK_FORWARD" then r = r + 0.10 end
    if prev_dist > cfg.M1_RANGE and action == "DASH_FWD" then r = r + 0.25 end
    if action == "WAIT" then
        if prev_dist <= cfg.M1_RANGE then r = r - 0.15 else r = r - 0.20 end
    end
    if action == "BLOCK" then
        if prev_dist > cfg.M1_RANGE then r = r - 0.10
        elseif dmg_taken > 0 then r = r + 0.20
        elseif prev.opp_charging then r = r + 0.30
        else r = r - 0.02 end
    end
    if action == "M1" then
        if prev_dist <= cfg.M1_RANGE then
            if dmg_dealt > 0 then r = r + 1.2
            elseif prev.opp_high_speed then r = r + 0.40
            elseif prev.opp_charging then r = r + 0.30
            else r = r - 0.10 end
        else r = r - 0.15 end
    end
    if action:find("SKILL") then
        if prev_dist <= cfg.SKILL_RANGE then
            if dmg_dealt > 0 then r = r + 1.5
            elseif prev.opp_rag_left > 0.2 then r = r + 0.40
            else r = r - 0.10 end
        else r = r - 0.15 end
    end
    if action == "DASH_FWD" then
        local was_far = prev_dist > cfg.M1_RANGE and prev_dist <= cfg.DASH_RANGE
        local now_near = cur_dist <= cfg.M1_RANGE
        if was_far and now_near then r = r + 0.80
        elseif was_far and closing > 5 then r = r + 0.20
        elseif prev_dist <= cfg.M1_RANGE then r = r - 0.35 end
    end
    if action == "DASH_SIDE" then
        if cur.opprag then r = r + 0.50
        elseif prev.opp_in_endlags then r = r + 0.60
        elseif prev.opp_high_speed then r = r + 0.40
        elseif prev.opp_charging then r = r + 0.40
        elseif prev_dist <= cfg.M1_RANGE and dmg_taken > 0 then r = r + 0.20
        elseif prev_dist <= cfg.M1_RANGE then r = r - 0.15 end
    end
    if action == "DASH_BACK" then
        if prev.myrag and not cur.myrag then r = r + 0.60
        elseif prev.opp_charging then r = r + 0.40
        elseif dmg_taken > 0 then r = r + 0.20
        elseif prev_dist <= cfg.M1_RANGE then r = r - 0.10 end
    end
    if action == "EVADE" then
        if prev.myrag and not cur.myrag then r = r + 0.60
        elseif prev.opp_charging then r = r + 0.50
        elseif dmg_taken > 0 then r = r + 0.20
        else r = r - 0.30 end
    end
    if action == "AWAKENING" then
        if cur.serious_mode then r = r + 1.0
        elseif num(cur.myhp, 100) < 30 then r = r + 0.50
        else r = r - 0.20 end
    end
    if num(cur.myhp, 100) < cfg.LOW_HP then
        if action == "WALK_BACK" or action == "DASH_BACK" then r = r + 0.15
        elseif action ~= "BLOCK" and action ~= "EVADE" then r = r - 0.10 end
    end
    if cur.is_stuck and action == "WAIT" then r = r - 0.30 end
    if dmg_dealt > 0 then r = r + 0.50 end
    if cur.serious_mode and dmg_dealt > 0 then r = r + 0.30 end
    return r, dmg_dealt
end

local ping = Ping.new()
local net = Network.new(CFG.STATE_DIM, CFG.HIDDEN, CFG.ACTION_DIM)
local perc = Perception.new(ping)
local vin = VirtualInput.new()
local emo = {Arousal = 0.27, Confid = 0.56, Aggr = 0.23, Caution = 0.28, Frust = 0.03, Flow = 0.44, Style = 0.5}
local prev_lock, prev_state, prev_action, prev_idx, prev_logp, prev_v
local buffer = {}
local TRAIN_EVERY = 32
local last_auto_save_step = 0
local training_lock = false
local last_decision_t = 0
local last_ui_t = 0
local decision_period = 1 / CFG.DECISION_HZ
local ui_period = 1 / CFG.UI_HZ
local last_done_t = 0

local AI = {_connections = {}, _gui = nil, _frame = nil, _body = nil, _startBtn = nil, _copyBtn = nil, _closeBtn = nil, _logViewer = nil}

function AI:start()
    STATE.paused = false; STATE.auto = true
    if AI._startBtn then AI._startBtn.Text = "PAUSAR"; AI._startBtn.BackgroundColor3 = Color3.fromRGB(80, 80, 140) end
    log("START")
end
function AI:pause()
    STATE.paused = true
    pcall(function() vin:release_all() end)
    if AI._startBtn then AI._startBtn.Text = "INICIAR"; AI._startBtn.BackgroundColor3 = Color3.fromRGB(50, 150, 80) end
    log("PAUSE")
end
function AI:save()
    local blob = {version = CFG.VERSION, step = STATE.step, reward = STATE.reward_acc, weights = net:to_table()}
    local ok = pcall(function()
        local json = HttpService:JSONEncode(blob)
        if FileIO.write(CFG.SAVE_PATH, json) then log("SAVE steps=%d", STATE.step) end
    end)
    if not ok then log("SAVE ERR") end
end
function AI:load()
    local ok = pcall(function()
        local raw = FileIO.read(CFG.SAVE_PATH)
        if not raw or raw == "" then log("LOAD no file"); return end
        local data = HttpService:JSONDecode(raw)
        local loaded_reward = data.reward or 0
        local loaded_steps = data.step or 0
        if loaded_steps > 5000 and loaded_reward < 2000 then log("LOAD reset"); STATE.step = 0; STATE.reward_acc = 0; return end
        if data.weights and net:from_table(data.weights) then
            STATE.step = loaded_steps; STATE.reward_acc = loaded_reward; STATE.loaded_from_disk = true
            log("LOAD ok steps=%d", STATE.step)
        end
    end)
    if not ok then log("LOAD ERR") end
end
function AI:copy_log()
    local text = table.concat(LOG, "\n")
    local copied = false
    if type(setclipboard) == "function" then copied = pcall(setclipboard, text) end
    log("COPY %s lines=%d", copied and "ok" or "no", #LOG)
    if AI._logViewer and AI._logViewer.Parent then
        local ta = AI._logViewer:FindFirstChildOfClass("TextBox")
        if ta then ta.Text = text end
    end
end
function AI:show_log()
    if AI._logViewer and AI._logViewer.Parent then pcall(function() AI._logViewer:Destroy() end); AI._logViewer = nil; return end
    local gui = AI._gui
    if not gui then return end
    local view = Instance.new("Frame")
    view.Size = UDim2.new(0, 340, 0, 320)
    view.Position = UDim2.new(0, 380, 0, 60)
    view.BackgroundColor3 = Color3.fromRGB(12, 12, 18)
    view.BorderSizePixel = 0
    view.ZIndex = 10
    view.Parent = gui
    AI._logViewer = view
    local ta = Instance.new("TextBox")
    ta.Size = UDim2.new(1, -8, 1, -30)
    ta.Position = UDim2.new(0, 4, 0, 26)
    ta.BackgroundColor3 = Color3.fromRGB(6, 6, 10)
    ta.TextColor3 = Color3.fromRGB(200, 220, 255)
    ta.Font = Enum.Font.Code
    ta.TextSize = 10
    ta.TextEditable = false
    ta.TextWrapped = true
    ta.MultiLine = true
    ta.Text = table.concat(LOG, "\n")
    ta.ZIndex = 11
    ta.Parent = view
end
function AI:destroy()
    STATE.paused = true; STATE.auto = false
    pcall(function() vin:release_all() end)
    if STATE.step > 0 then pcall(function() self:save() end) end
    for _, c in ipairs(AI._connections) do pcall(function() c:Disconnect() end) end
    AI._connections = {}
    if AI._gui then pcall(function() AI._gui:Destroy() end); AI._gui = nil end
    AI._logViewer = nil
    log("DESTROYED")
end

local function build_ui()
    local pg = LP:FindFirstChild("PlayerGui") or LP:WaitForChild("PlayerGui", 10)
    if not pg then log("UI ERR: no PlayerGui"); return end
    local gui = Instance.new("ScreenGui")
    gui.Name = "TSB_SAITAMA_UI"
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = 999
    gui.Parent = pg
    AI._gui = gui
    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(0, 260, 0, 130)
    frame.Position = UDim2.new(0, 20, 0, 60)
    frame.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
    frame.BorderSizePixel = 0
    frame.Parent = gui
    AI._frame = frame
    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, 0, 0, 28)
    title.BackgroundColor3 = Color3.fromRGB(38, 38, 52)
    title.BorderSizePixel = 0
    title.Text = "SAITAMA " .. CFG.VERSION
    title.TextColor3 = Color3.new(1, 1, 1)
    title.Font = Enum.Font.Code
    title.TextSize = 12
    title.Parent = frame
    local startBtn = Instance.new("TextButton")
    startBtn.Size = UDim2.new(0, 120, 0, 40)
    startBtn.Position = UDim2.new(0, 10, 0, 38)
    startBtn.BackgroundColor3 = Color3.fromRGB(50, 150, 80)
    startBtn.TextColor3 = Color3.new(1, 1, 1)
    startBtn.Font = Enum.Font.GothamBold
    startBtn.TextSize = 14
    startBtn.Text = "INICIAR"
    startBtn.BorderSizePixel = 0
    startBtn.Active = true
    startBtn.Parent = frame
    AI._startBtn = startBtn
    startBtn.Activated:Connect(function() if STATE.paused then AI:start() else AI:pause() end end)
    local copyBtn = Instance.new("TextButton")
    copyBtn.Size = UDim2.new(0, 120, 0, 40)
    copyBtn.Position = UDim2.new(0, 130, 0, 38)
    copyBtn.BackgroundColor3 = Color3.fromRGB(70, 130, 90)
    copyBtn.TextColor3 = Color3.new(1, 1, 1)
    copyBtn.Font = Enum.Font.GothamBold
    copyBtn.TextSize = 14
    copyBtn.Text = "COPIAR LOG"
    copyBtn.BorderSizePixel = 0
    copyBtn.Active = true
    copyBtn.Parent = frame
    AI._copyBtn = copyBtn
    copyBtn.Activated:Connect(function() AI:copy_log(); AI:show_log() end)
    local closeBtn = Instance.new("TextButton")
    closeBtn.Size = UDim2.new(0, 24, 0, 24)
    closeBtn.Position = UDim2.new(1, -28, 0, 2)
    closeBtn.BackgroundColor3 = Color3.fromRGB(200, 55, 55)
    closeBtn.TextColor3 = Color3.new(1, 1, 1)
    closeBtn.Font = Enum.Font.GothamBold
    closeBtn.TextSize = 14
    closeBtn.Text = "X"
    closeBtn.BorderSizePixel = 0
    closeBtn.Active = true
    closeBtn.Parent = frame
    AI._closeBtn = closeBtn
    closeBtn.Activated:Connect(function() AI:destroy() end)
    local status = Instance.new("TextLabel")
    status.Size = UDim2.new(1, -16, 0, 44)
    status.Position = UDim2.new(0, 8, 0, 82)
    status.BackgroundTransparency = 1
    status.Text = "Esperando objetivo..."
    status.TextColor3 = Color3.fromRGB(200, 225, 255)
    status.Font = Enum.Font.Code
    status.TextSize = 10
    status.TextWrapped = true
    status.TextXAlignment = Enum.TextXAlignment.Left
    status.TextYAlignment = Enum.TextYAlignment.Top
    status.Parent = frame
    AI._body = status
    log("UI OK")
end

local function format_panel()
    local l = perc.lock
    if not l then return "Sin objetivo" end
    return string.format("DIST %.1f  HP %d/%d\nOPP %s\nR:%+.1f  STEP:%d\nACT:%s  KL:%.3f",
        num(l.flat_dist, 0), num(l.myhp, 100), num(l.opphp, 100),
        tostring(l.opp_last_action), STATE.reward_acc, STATE.step, STATE.last_act, STATE.kl)
end

local function action_mask(lock, rel, cfg)
    local m = {}; for i = 1, cfg.ACTION_DIM do m[i] = 1 end
    if perc.self_cd.dash > 0 then m[10] = 0; m[12] = 0 end
    if perc.self_cd.side_dash > 0 then m[11] = 0 end
    if perc.self_cd.skill1 > 0 then m[6] = 0 end
    if perc.self_cd.skill2 > 0 then m[7] = 0 end
    if perc.self_cd.skill3 > 0 then m[8] = 0 end
    if perc.self_cd.skill4 > 0 then m[9] = 0 end
    if perc.self_cd.awakening > 0 or lock.serious_mode then m[15] = 0 end
    return m
end

local function react_now(lock, rel)
    local now = os.clock(); local dist = num(lock.flat_dist, 999); local myhp = num(lock.myhp, 100)
    if lock.is_stuck and now - STATE.unstuck_t > 0.4 then
        STATE.unstuck_t = now; vin:release_dirs()
        if perc.self_cd.side_dash <= 0 then
            vin:execute("DASH_SIDE", lock); perc.self_cd.side_dash = CFG.CD_SIDE_DASH; perc.self_cd.dash = CFG.CD_FRONT_BACK_DASH
            STATE.last_act = "UNSTUCK"; STATE.reaction_mode = true; return true
        end
    end
    if lock.myrag and perc.self_cd.side_dash <= 0 then
        vin:execute("DASH_SIDE", lock); perc.self_cd.side_dash = CFG.CD_SIDE_DASH; perc.self_cd.dash = CFG.CD_FRONT_BACK_DASH
        STATE.last_act = "RAGDOLL"; STATE.reaction_mode = true; return true
    end
    if lock.opp_charging and dist <= CFG.M1_RANGE + 2 and perc.self_cd.side_dash <= 0 then
        vin:execute("DASH_SIDE", lock); perc.self_cd.side_dash = CFG.CD_SIDE_DASH; perc.self_cd.dash = CFG.CD_FRONT_BACK_DASH
        STATE.last_act = "DODGE"; STATE.reaction_mode = true; return true
    end
    if lock.opprag and num(lock.opp_rag_left, 0) > 0.15 and dist <= CFG.M1_RANGE and perc.self_cd.m1 <= 0 then
        vin:execute("M1", lock); perc.self_cd.m1 = CFG.CD_M1_UNBLOCKABLE; STATE.last_attack_t = now; STATE.last_attack_type = "M1"; STATE.m1_attempts = STATE.m1_attempts + 1
        STATE.last_act = "PUNISH_M1"; STATE.reaction_mode = true; return true
    end
    if myhp < CFG.LOW_HP and not lock.serious_mode and perc.self_cd.awakening <= 0 then
        vin:execute("AWAKENING", lock); perc.self_cd.awakening = CFG.CD_AWAKENING_DUR; STATE.serious_mode = true; STATE.serious_mode_t = now
        STATE.last_act = "SERIOUS"; STATE.reaction_mode = true; return true
    end
    if dist <= CFG.M1_RANGE and not lock.opprag and perc.self_cd.m1 <= 0 and myhp > 5 then
        vin:execute("M1", lock); perc.self_cd.m1 = CFG.CD_M1_UNBLOCKABLE; STATE.last_attack_t = now; STATE.last_attack_type = "M1"; STATE.m1_attempts = STATE.m1_attempts + 1
        STATE.last_act = "AUTO_M1"; STATE.reaction_mode = true; return true
    end
    STATE.reaction_mode = false; return false
end

local function detect_done(lock)
    if not lock or not lock.target then return false, 0 end
    if num(lock.myhp, 100) <= 0 then return true, -5.0 end
    if num(lock.opphp, 100) <= 0 then return true, 10.0 end
    return false, 0
end

local function run_decision()
    local lock = perc:tick(); local rel = relational(lock, CFG)
    emo = emotion(emo, rel, lock); STATE.style = emo.Style > 0.5 and "AGGRESSIVE" or "PASIVE"
    local s = encode(lock, rel, emo, lock.ping_ms, CFG)
    if STATE.paused or not STATE.auto then STATE.last_act = "PAUSED"; prev_lock = lock; prev_state = s; return end
    if react_now(lock, rel) then return end
    local probs = net:forward_policy(s); local v = net:forward_value(s)
    local mask = action_mask(lock, rel, CFG); local a_idx = sample_masked(probs, mask)
    local a_name = CFG.ACTIONS[a_idx] or "WAIT"
    local dist = num(lock.flat_dist, 999); local myhp = num(lock.myhp, 100)
    if dist > 30 then
        if perc.self_cd.dash <= 0 and dist <= CFG.DASH_RANGE then a_name = "DASH_FWD"; a_idx = 10 else a_name = "WALK_FORWARD"; a_idx = 1 end
    elseif dist > CFG.M1_RANGE then
        if perc.self_cd.dash <= 0 and dist > CFG.M1_RANGE * 1.3 then a_name = "DASH_FWD"; a_idx = 10 else a_name = "WALK_FORWARD"; a_idx = 1 end
    else
        if perc.self_cd.m1 <= 0 and myhp > CFG.LOW_HP then a_name = "M1"; a_idx = 5
        elseif perc.self_cd.skill1 <= 0 then a_name = "SKILL1_NORMAL_PUNCH"; a_idx = 6
        elseif perc.self_cd.skill2 <= 0 then a_name = "SKILL2_CONSECUTIVE"; a_idx = 7
        else a_name = "BLOCK"; a_idx = 13 end
    end
    if a_name == "M1" or a_name:find("SKILL") then vin:face_opponent(lock) end
    local reward, dmg_dealt = 0, 0
    if prev_lock then reward, dmg_dealt = reward_from(prev_lock, lock, prev_action, STATE.style, CFG); STATE.reward_acc = STATE.reward_acc + reward end
    local done, terminal_r = detect_done(lock); reward = reward + terminal_r
    if prev_action == "M1" and dmg_dealt > 0 then STATE.m1_damage_events = STATE.m1_damage_events + 1; STATE.reward_acc = STATE.reward_acc + 8.0; log("M1_HIT dmg=%d", dmg_dealt) end
    if prev_state and prev_action then table.insert(buffer, {s = prev_state, a = prev_idx, r = reward, v_old = prev_v, logp_old = prev_logp, v_next = done and 0 or v, done = done}) end
    if done then
        local now_d = os.clock()
        if now_d - last_done_t > 2.0 then log("EPISODE myhp=%d opphp=%d", num(lock.myhp, 0), num(lock.opphp, 0)); last_done_t = now_d end
        prev_lock = nil; prev_state = nil; prev_action = nil; prev_idx = nil; prev_logp = nil; prev_v = nil; return
    end
    if a_name == "M1" then STATE.m1_attempts = STATE.m1_attempts + 1 end
    vin:execute(a_name, lock)
    if a_name == "M1" then perc.self_cd.m1 = CFG.CD_M1_UNBLOCKABLE; STATE.last_attack_t = os.clock(); STATE.last_attack_type = "M1" end
    if a_name == "SKILL1_NORMAL_PUNCH" then perc.self_cd.skill1 = 1.0; STATE.last_attack_t = os.clock() end
    if a_name == "SKILL2_CONSECUTIVE" then perc.self_cd.skill2 = 2.0; STATE.last_attack_t = os.clock() end
    if a_name == "SKILL3_SHOVE" then perc.self_cd.skill3 = 3.0; STATE.last_attack_t = os.clock() end
    if a_name == "SKILL4_UPPERCUT" then perc.self_cd.skill4 = 4.0; STATE.last_attack_t = os.clock() end
    if a_name == "DASH_FWD" then perc.self_cd.dash = CFG.CD_FRONT_BACK_DASH end
    if a_name == "DASH_SIDE" or a_name == "DASH_BACK" then perc.self_cd.side_dash = CFG.CD_SIDE_DASH; perc.self_cd.dash = CFG.CD_FRONT_BACK_DASH end
    if a_name == "EVADE" then perc.self_cd.evade = 2.0 end
    if a_name == "AWAKENING" then perc.self_cd.awakening = CFG.CD_AWAKENING_DUR; STATE.serious_mode = true; STATE.serious_mode_t = os.clock() end
    if a_name == "BLOCK" then STATE.last_block_t = os.clock() end
    STATE.last_act = a_name; prev_lock = lock; prev_state = s; prev_action = a_name; prev_idx = a_idx
    prev_logp = math.log((probs[a_idx] or 1e-12) + 1e-12); prev_v = v; STATE.entropy = entropy(probs); STATE.step = STATE.step + 1
    if STATE.step % 25 == 0 then log("STEP=%d ACT=%s R=%.2f ACC=%.1f DIST=%.1f HP=%d/%d", STATE.step, a_name, reward, STATE.reward_acc, dist, myhp, num(lock.opphp, 100)) end
    if #buffer >= TRAIN_EVERY then
        training_lock = true; local batch = buffer; buffer = {}
        task.spawn(function()
            local ok, kl = pcall(function() return net:ppo_update_yielding(batch, CFG) end)
            if ok then STATE.kl = kl or 0 end
            training_lock = false; log("PPO n=%d kl=%.4f", #batch, STATE.kl)
        end)
    end
    if STATE.step - last_auto_save_step >= CFG.AUTO_SAVE_EVERY then
        last_auto_save_step = STATE.step
        task.spawn(function() pcall(function() AI:save() end) end)
    end
end

log("INIT %s", CFG.VERSION)
build_ui()
task.spawn(function() task.wait(0.5); AI:load() end)

local hb = RunService.Heartbeat:Connect(function()
    local now = os.clock()
    if now - last_decision_t >= decision_period then
        last_decision_t = now
        if training_lock then vin:housekeep(); return end
        local ok, err = pcall(run_decision)
        if not ok then log("ERR %s", tostring(err)); return end
    end
    if not training_lock then vin:housekeep() end
    if now - last_ui_t >= ui_period then
        last_ui_t = now
        if AI._body then local ok, txt = pcall(format_panel); if ok then AI._body.Text = txt end end
    end
end)
table.insert(AI._connections, hb)
log("LISTO")
