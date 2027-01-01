-- Le mini cittadelle: gli schemi e quale scegliere. Quando farne una lo dice difese.lua, dove base.lua.
-- X e Z sono l'angolo della gonna rispetto al centro, con il nemico verso -z (script_lua/mappe/disegna_cittadelle.py).

local Pianta = import('/mods/AI-Ultimate/lua/pianta.lua')

-- La gonna disegnata: torrette e contraeree T1 sono larghe 1, quelle sopra 2
local GONNA = { scudo = 6, antimissile = 2, artiglieria = 2, grossa = 4, muro = 1 }

local function P(ruolo, livello, x, z) return { Ruolo = ruolo, Livello = livello, X = x, Z = z } end
local function T(livello, x, z) return P('torretta', livello, x, z) end
local function A(livello, x, z) return P('contraerea', livello, x, z) end
local function S(livello, x, z) return P('scudo', livello, x, z) end
local function M(x, z) return P('antimissile', 2, x, z) end

-- `muri`: gruppi di muretti, ognuno una lista di { x, z }
local function Schema(nome, lato, livello, pezzi, muri)
    for i = 1, table.getn(muri) do
        for j = 1, table.getn(muri[i]) do
            local muro = P('muro', 1, muri[i][j][1], muri[i][j][2])
            muro.Gruppo = i
            table.insert(pezzi, muro)
        end
    end
    return { Nome = nome, Lato = lato, Livello = livello, Pezzi = pezzi }
end

local function Fila(x0, x1, z)
    local muri = {}
    for x = x0, x1 do table.insert(muri, { x, z }) end
    return muri
end

SCHEMI = {
    Schema('guardia', 'terra', 1,
        { T(1, -3, 0), T(1, 2, 0), A(1, 0, 2) },
        { Fila(-5, -1, -2), Fila(1, 5, -2) }),
    Schema('fortino', 'terra', 2,
        { S(2, -3, -1), T(2, -8, -5), T(2, -1, -7), T(2, 6, -5), A(2, -7, 4), A(2, 5, 4) },
        { Fila(-3, 2, -9), Fila(-10, -6, -7), Fila(5, 9, -7) }),
    Schema('nido', 'aria', 2,
        { S(2, -3, -3), A(2, -7, -6), A(2, 5, -6), A(2, -7, 4), A(2, 5, 4), A(2, -1, 6), T(2, -1, -7) },
        { Fila(-2, 1, -9) }),
    Schema('muraglione', 'terra', 2,
        { T(2, -13, -1), T(2, -7, -4), T(2, -1, -7), T(2, 5, -10), T(2, 11, -13), S(2, -8, 2), S(2, 4, -4),
            A(2, 0, 2), A(2, 12, -6), M(0, -2) },
        {
            { { -15, -2 }, { -14, -3 }, { -13, -4 }, { -12, -4 }, { -11, -4 }, { -10, -5 } },
            { { -7, -6 }, { -6, -7 }, { -5, -8 }, { -4, -8 }, { -3, -8 }, { -2, -9 } },
            { { 1, -10 }, { 2, -11 }, { 3, -12 }, { 4, -12 }, { 5, -12 }, { 6, -13 } },
            { { 9, -14 }, { 10, -15 }, { 11, -16 }, { 12, -16 }, { 13, -16 }, { 14, -17 } },
        }),
    Schema('cittadella', 'terra', 3,
        { S(3, -3, -1), T(3, -13, -8), T(3, -5, -12), T(3, 3, -12), T(3, 11, -8), A(3, -13, 3), A(3, 11, 3),
            A(2, -9, 10), A(2, 7, 10), M(-7, -5), M(5, -5), P('artiglieria', 2, -1, 9) },
        { Fila(-16, -10, -11), Fila(-7, 6, -15), Fila(9, 15, -11) }),
    Schema('bastione', 'terra', 2,
        { P('grossa', 2, -2, -8), S(2, -10, -1), S(2, 4, -1), T(2, -9, -9), T(2, 7, -9), A(2, -4, 6), A(2, 2, 6),
            M(-1, 0) },
        { Fila(-4, 3, -11), Fila(-12, -7, -11), Fila(6, 11, -11) }),
}

function Gonna(pezzo) return GONNA[pezzo.Ruolo] or (pezzo.Livello == 1 and 1 or 2) end

local function DueSuTre() return Random(1, 3) <= 2 end

-- Quali pezzi ci sono questa volta: nil è un pezzo facoltativo lasciato fuori
local function Facoltativi(schema)
    local fuori, contraeree, gruppi = {}, {}, {}
    for i = 1, table.getn(schema.Pezzi) do
        local p = schema.Pezzi[i]
        if p.Ruolo == 'contraerea' and schema.Lato ~= 'aria' then
            table.insert(contraeree, i)
        elseif p.Ruolo == 'antimissile' or p.Ruolo == 'artiglieria' then
            fuori[i] = not DueSuTre()
        elseif p.Ruolo == 'muro' then
            if gruppi[p.Gruppo] == nil then gruppi[p.Gruppo] = DueSuTre() end
            fuori[i] = not gruppi[p.Gruppo]
        end
    end
    local una = nil
    if contraeree[1] then
        una = contraeree[Random(1, table.getn(contraeree))]
        fuori[una] = not DueSuTre()
    end
    return fuori, una
end

local function Facoltativo(pezzo, i, una)
    return i == una or pezzo.Ruolo == 'muro' or pezzo.Ruolo == 'antimissile' or pezzo.Ruolo == 'artiglieria'
end

-- Lo schema con gli ID veri, o nil se un pezzo che ci vuole non si sa fare. `scelta(ruolo, livello, gonna)` dà un ID
-- o nil. I pezzi tornano con l'angolo della loro gonna, al centro del posto disegnato.
function Componi(schema, scelta)
    local fuori, una = Facoltativi(schema)
    local specchio = Random(1, 2) == 1
    local uguali, primo = {}, {}
    local pezzi, massa = {}, 0
    for i = 1, table.getn(schema.Pezzi) do
        local p = schema.Pezzi[i]
        if not fuori[i] then
            local gonna = Gonna(p)
            local chiave = p.Ruolo .. p.Livello
            if uguali[chiave] == nil then
                uguali[chiave] = (p.Ruolo ~= 'torretta' and p.Ruolo ~= 'contraerea') or Random(1, 2) == 1
            end
            local id = uguali[chiave] and primo[chiave]
            if not id then
                id = scelta(p.Ruolo, p.Livello, gonna)
                -- in FAF solo la UEF ha la torretta T3
                if not id and p.Ruolo == 'torretta' and p.Livello == 3 then id = scelta(p.Ruolo, 2, gonna) end
                primo[chiave] = id
            end
            if id then
                local f = Pianta.Forma(id)
                local x = p.X
                if specchio then x = -(p.X + gonna) end
                table.insert(pezzi, {
                    Id = id, Ruolo = p.Ruolo, Muro = p.Ruolo == 'muro' or nil,
                    X = x + (gonna - f.LatoX) / 2, Z = p.Z + (gonna - f.LatoZ) / 2,
                })
                massa = massa + __blueprints[id].Economy.BuildCostMass
            elseif not Facoltativo(p, i, una) then
                return nil
            end
        end
    end
    return { Nome = schema.Nome, Lato = schema.Lato, Livello = schema.Livello, Specchio = specchio, Pezzi = pezzi,
        Massa = massa }
end

-- Una cittadella per quel lato, o nil. o: Scudo = la base ha un primo scudo finito, Ultima = il nome dell'ultima fatta,
-- Esclusa(nome) = senza posto da poco, Tetto = la massa che ci sta
function Scegli(lato, scelta, o)
    local fattibili, alto = {}, 0
    for i = 1, table.getn(SCHEMI) do
        local schema = SCHEMI[i]
        if schema.Lato == lato and (schema.Livello == 1 or o.Scudo) then
            local c = Componi(schema, scelta)
            if c then
                table.insert(fattibili, c)
                alto = math.max(alto, c.Livello)
            end
        end
    end
    local buone = {}
    for i = 1, table.getn(fattibili) do
        local c = fattibili[i]
        if c.Livello >= alto - 1 and c.Nome ~= o.Ultima and not o.Esclusa(c.Nome) and c.Massa <= o.Tetto then
            table.insert(buone, c)
        end
    end
    if not buone[1] then return nil end
    return buone[Random(1, table.getn(buone))]
end
