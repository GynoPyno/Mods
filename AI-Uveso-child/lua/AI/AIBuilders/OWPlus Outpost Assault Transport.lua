-- OWPlus Outpost Assault Transport.lua
--
-- Sess.111 (E2-3, navetta d'assalto): la fabbrica AEREA di ogni avamposto costruisce i trasporti con cui il plotone d'attacco del suo avamposto
-- puo' volare (OWPlusAssaultTransport.lua). Un trasporto prodotto qui resta marcato col suo avamposto (hook FactoryFinishBuilding in
-- hook/lua/sim/FactoryBuilderManager.lua): i claim di avamposto non lo prendono (OWPlusFindIdleTransport lo salta).
--
-- Scelte di design:
--  * Due builder per tier, scelti per PRIORITA': T2AirTransport (19690) e T1AirTransport (19680). Con una fabbrica aerea T1 il motore scarta il
--    template T2 (BuilderParamCheck/CanBuildPlatoon) e passa al T1; con una T2 vince il T2 (6 posti medi, 14 piccoli contro 2 e 6 del T1).
--    T3AirTransport non e' usato in questa fase (costo da decidere).
--  * Priorita' sopra il catalogo aereo (18670 + Random 1-1000 = max 19670) e sotto gli ingegneri d'avamposto (19700-19720): costruisce un
--    trasporto solo quando OWPlusAssaultFleetNeeded e' vero (unita' in attesa, posti medi insufficienti, tetto per armata non raggiunto).
--  * Disattivato dal flag OWPlusAssaultTransportDisabled (PriorityFunction = 0; Priority statica presente: un Builder con sola
--    PriorityFunction viene scartato dal motore) e da OWPlusMultiFactoryDisabled (senza fabbrica aerea di avamposto non ha senso).

local categories = categories
local OWPlusLogCond = '/mods/AI-Uveso-child/lua/AI/OWPlusLogConditions.lua'
local OWPlusAssaultCond = '/mods/AI-Uveso-child/lua/AI/OWPlusAssaultTransport.lua'
local OWPlusFactoryTargetsMod = import('/mods/AI-Uveso-child/lua/AI/OWPlusFactoryTargets.lua')

local OWPLUS_ASSAULT_T2_PRIORITY = 19690
local OWPLUS_ASSAULT_T1_PRIORITY = 19680
local OWPLUS_ASSAULT_MIN_ENGINEERS = 5

local function OWPlusAssaultBuilder(name, template, priority)
    return Builder {
        BuilderName = name,
        PlatoonTemplate = template,
        Priority = priority,
        PriorityFunction = function(self, aiBrain)
            if OWPlusFactoryTargetsMod.OWPlusAssaultTransportDisabled or OWPlusFactoryTargetsMod.OWPlusMultiFactoryDisabled then
                return 0
            end
            return priority
        end,
        BuilderConditions = {
            { OWPlusLogCond, 'OWPlusOutpostAttackEnabled', {} },
            { OWPlusLogCond, 'OWPlusIsOutpostLocation', { 'LocationType' } },
            { OWPlusLogCond, 'OWPlusFactoryNotUpgrading', { 'LocationType', 'Assault Transport' } },
            { OWPlusLogCond, 'OWPlusDebugEngineersAtLeast', { 'LocationType', OWPLUS_ASSAULT_MIN_ENGINEERS, 'Assault Transport' } },
            { OWPlusAssaultCond, 'OWPlusAssaultFleetNeeded', { 'LocationType' } },
        },
        BuilderType = 'Air',
    }
end

BuilderGroup {
    BuilderGroupName = 'OWPlus Outpost Assault Transport',
    BuildersType = 'FactoryBuilder',
    OWPlusAssaultBuilder('OWPlus Outpost Assault Transport T2', 'T2AirTransport', OWPLUS_ASSAULT_T2_PRIORITY),
    OWPlusAssaultBuilder('OWPlus Outpost Assault Transport T1', 'T1AirTransport', OWPLUS_ASSAULT_T1_PRIORITY),
}

LOG('[OWPlus-ASSALTO] OWPlus Outpost Assault Transport: registrati 2 builder (T2 ' .. OWPLUS_ASSAULT_T2_PRIORITY .. ', T1 ' .. OWPLUS_ASSAULT_T1_PRIORITY
    .. '), navetta disattivata=' .. tostring(OWPlusFactoryTargetsMod.OWPlusAssaultTransportDisabled))
