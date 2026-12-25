-- plays the tool of the water network in this game, as PlumbingEditMode does; what was sent is kept in MPZ.TP.sent
local W = api.world.GetWorldAPIs() local P = W.park
local G = { sent = {} } MPZ.TP = G
local prev = MPZ.PlumbSend0 or MPZ.Coop.N.send
G.Hook = function() if not G.old then G.old = MPZ.Coop.N.send MPZ.Coop.N.send = function(s, ...) if tostring(s):sub(1, 5) == "PIPE|" then G.sent[#G.sent + 1] = s end return G.old(s, ...) end end end
G.Hook()
local function wait(fn) MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function() local ok, e = pcall(fn) G.res = tostring(ok) .. " " .. tostring(e) end) end
G.Nodes = function() local r = {} for _, l in pairs(W.gameterrain:GetAllLakes()) do r[#r + 1] = P:GetPlumbingNodeForLake(l) end table.sort(r, function(a, b) return P:GetPlumbingNodePosition(a):GetX() < P:GetPlumbingNodePosition(b):GetX() end) return r end
G.Take = function() local s = table.concat(G.sent, "#") G.sent = {} return s end
-- a junction at that place, joined to a node, then to another one: what a player does with three clicks
G.Line = function(a, x, y, z, b)
  G.res = "running"
  wait(function()
    local tok = api.entity.CreateRequestCompletionToken()
    local T, Q, V = require("TransformQ"), require("Quaternion"), require("Vector3")
    G.j = api.entity.InstantiatePrefab("PlumbingJunction", nil, tok, T.FromOrPos(Q.Identity, V:new(x, y, z)))
    while not api.entity.HaveRequestsCompleted(tok) do if api.task.YieldFrame() then return "left" end end
    local r1 = P:PlumbingAddPipe(a, G.j) local r2 = P:PlumbingAddPipe(G.j, b)
    return tostring(r1) .. " " .. tostring(r2)
  end)
end
-- two junctions twelve metres apart, joined
G.Pair = function(x, y, z)
  wait(function()
    local tok = api.entity.CreateRequestCompletionToken()
    local T, Q, V = require("TransformQ"), require("Quaternion"), require("Vector3")
    local a = api.entity.InstantiatePrefab("PlumbingJunction", nil, tok, T.FromOrPos(Q.Identity, V:new(x, y, z)))
    local b = api.entity.InstantiatePrefab("PlumbingJunction", nil, tok, T.FromOrPos(Q.Identity, V:new(x + 12, y, z)))
    while not api.entity.HaveRequestsCompleted(tok) do if api.task.YieldFrame() then return "left" end end
    return P:PlumbingAddPipe(a, b)
  end)
end
return "pipe tests ready"
