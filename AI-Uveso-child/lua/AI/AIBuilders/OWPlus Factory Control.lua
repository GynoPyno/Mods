local categories = categories
local UCBC = '/lua/editor/UnitCountBuildConditions.lua'
local EBC  = '/lua/editor/EconomyBuildConditions.lua'
-- Sess.100 parte 9: obiettivi/censimento per base (vedi OWPlusFactoryTargets.lua)
local OWPlusFactoryTargetsFile = '/mods/AI-Uveso-child/lua/AI/OWPlusFactoryTargets.lua'
local OWPlusFactoryTargetsMod = import(OWPlusFactoryTargetsFile)

-- ===========================================================================
-- OWPlus Factory Builders — rimpiazza 'U1 Factory Builders ADAPTIVE' di Uveso
--
-- Uveso ADAPTIVE usa HaveUnitRatioVersusCap { 0.024, '<', FACTORY } che
-- permette 0.024 × unitCap fabbriche (es. 24 con unitCap=1000).
-- Questo gruppo usa invece un cap numerico fisso su TUTTE le fabbriche (HQ + support):
--   Land: max 5 factories totali
--   Air:  max 4 factories totali
-- IMPORTANTE: non escludere SUPPORTFACTORY dal conteggio — le support factory sono
-- T1 HQ aggiornati in-place. Escluderle crea un loop: upgrade T1→support abbassa il
-- count, il builder ricostruisce un T1, portando al doppio delle fabbriche volute.
-- ===========================================================================
BuilderGroup {
    BuilderGroupName = 'OWPlus Factory Builders',
    BuildersType = 'EngineerBuilder',

    -- ========================= --
    --   LAND — solo CDR, 1 al centro (MAIN)
    --   Le altre 4 land factory sono gestite da OWPlus Dispersed Base.lua
    --   schema 'x' (BASE_NE/SE/SW/NW a 46 unità in diagonale).
    -- ========================= --
    -- [DISABILITATO] OWPlus Land Factory Cap (ingegneri normali)
    -- → rimpiazzato da OWPlus Dispersed Base che manda gli ingegneri ai nodi diagonali

    Builder {
        BuilderName = 'OWPlus Land Factory Cap Commander',
        PlatoonTemplate = 'CommanderBuilder',
        Priority = 15500,
        DelayEqualBuildPlattons = {'Factories', 5},
        BuilderConditions = {
            { UCBC, 'CheckBuildPlattonDelay', { 'Factories' } },
            { EBC,  'GreaterThanEconStorageRatio', { 0.05, 0.30 } },
            { EBC,  'GreaterThanEconTrend', { 0.0, 0.0 } },
            { UCBC, 'HaveLessThanUnitsWithCategory', { 1,
                categories.STRUCTURE * categories.FACTORY * categories.LAND } },
            { UCBC, 'HaveLessThanUnitsInCategoryBeingBuilt', { 1,
                categories.STRUCTURE * categories.FACTORY * categories.LAND * categories.TECH1 } },
        },
        BuilderType = 'Any',
        BuilderData = {
            Construction = {
                LocationType = 'LocationType',
                AdjacencyCategory = categories.ENERGYPRODUCTION,
                AvoidCategory = categories.STRUCTURE * (categories.FACTORY + categories.MASSEXTRACTION),
                maxUnits = 0,
                maxRadius = 2,
                BuildStructures = { 'T1LandFactory' },
            }
        },
    },

    -- ========================= --
    --   AIR — gestite da OWPlus Dispersed Base.lua (una per sub-location diagonale)
    -- ========================= --
    -- [DISABILITATO] OWPlus Air Factory Cap (ingegneri normali)
    -- [DISABILITATO] OWPlus Air Factory Cap Commander (CDR)
    -- → entrambi rimpiazzati da OWPlus Dispersed Base

    -- ========================= --
    --   MULTI-FABBRICA MAIN (sess.100 parte 9, piano fabbriche approvato)
    --   Obiettivo MAIN: 3 terra + 2 aria (OWPlusFactoryTargets.lua), contate col CENSIMENTO
    --   FISICO della base (non i conteggi globali dei builder nativi, che scattano solo con
    --   <2 terra totali e con >3 terra per l'aria). Priorita' 17880 = quella dei "2nd" nativi:
    --   restano sopra difese/scudi (15000) e sotto economia/storage. Spegnibili col flag
    --   OWPlusMultiFactoryDisabled (PriorityFunction = 0). Le guardie economiche/di
    --   serializzazione sono copiate da 'U1 Factory Builders 1st' (Base Factory.lua:21-132);
    --   il tetto MaxCapFactory (0.024 x unit cap) NON e' replicato: decisione utente "nessun
    --   tetto globale, solo per-location".
    -- ========================= --
    Builder {
        BuilderName = 'OWPlus MultiFactory Land MAIN Commander',
        PlatoonTemplate = 'CommanderBuilder',
        Priority = 17880,
        PriorityFunction = OWPlusFactoryTargetsMod.OWPlusMultiFactoryPriority(17880),
        DelayEqualBuildPlattons = {'Factories', 5},
        BuilderConditions = {
            { UCBC, 'CheckBuildPlattonDelay', { 'Factories' } },
            { EBC,  'GreaterThanEconIncome', { 0.8, 12.0 } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesAtLeast', { 'MAIN', 1, 'land', 'MultiFactory Land MAIN Commander' } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesBelowTarget', { 'MAIN', 'land', 'MultiFactory Land MAIN Commander' } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesNotBuilding', { 'MAIN', 'land', 'MultiFactory MAIN' } },
        },
        BuilderType = 'Any',
        BuilderData = {
            Construction = {
                Location = 'LocationType',
                AdjacencyCategory = categories.ENERGYPRODUCTION,
                AvoidCategory = categories.STRUCTURE * (categories.FACTORY + categories.MASSEXTRACTION),
                maxUnits = 0,
                maxRadius = 5,
                BuildStructures = { 'T1LandFactory' },
            }
        },
    },

    Builder {
        BuilderName = 'OWPlus MultiFactory Land MAIN',
        PlatoonTemplate = 'EngineerBuilder',
        Priority = 17880,
        PriorityFunction = OWPlusFactoryTargetsMod.OWPlusMultiFactoryPriority(17880),
        DelayEqualBuildPlattons = {'Factories', 5},
        BuilderConditions = {
            { UCBC, 'CheckBuildPlattonDelay', { 'Factories' } },
            { EBC,  'GreaterThanEconIncome', { 0.8, 12.0 } },
            { EBC,  'GreaterThanEconStorageRatio', { 0.05, 0.70 } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesAtLeast', { 'MAIN', 1, 'land', 'MultiFactory Land MAIN' } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesBelowTarget', { 'MAIN', 'land', 'MultiFactory Land MAIN' } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesNotBuilding', { 'MAIN', 'land', 'MultiFactory MAIN' } },
        },
        BuilderType = 'Any',
        BuilderData = {
            Construction = {
                Location = 'LocationType',
                AdjacencyCategory = categories.ENERGYPRODUCTION,
                AvoidCategory = categories.STRUCTURE * (categories.FACTORY + categories.MASSEXTRACTION),
                maxUnits = 0,
                maxRadius = 5,
                BuildStructures = { 'T1LandFactory' },
            }
        },
    },

    -- Aria: NON prima della 1a fabbrica terra (con priorita' 17880 > 15500 del CDR terra
    -- costruirebbe l'aria per prima) -> gate OWPlusFactoriesAtLeast MAIN terra >= 1.
    Builder {
        BuilderName = 'OWPlus MultiFactory Air MAIN Commander',
        PlatoonTemplate = 'CommanderBuilder',
        Priority = 17880,
        PriorityFunction = OWPlusFactoryTargetsMod.OWPlusMultiFactoryPriority(17880),
        DelayEqualBuildPlattons = {'Factories', 5},
        BuilderConditions = {
            { UCBC, 'CheckBuildPlattonDelay', { 'Factories' } },
            { EBC,  'GreaterThanEconStorageRatio', { 0.01, 0.01 } },
            { EBC,  'GreaterThanEconIncome', { 0.8, 0.1 } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesAtLeast', { 'MAIN', 1, 'land', 'MultiFactory Air MAIN Commander' } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesBelowTarget', { 'MAIN', 'air', 'MultiFactory Air MAIN Commander' } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesNotBuilding', { 'MAIN', 'air', 'MultiFactory MAIN' } },
        },
        BuilderType = 'Any',
        BuilderData = {
            Construction = {
                Location = 'LocationType',
                BuildStructures = { 'T1AirFactory' },
            }
        },
    },

    Builder {
        BuilderName = 'OWPlus MultiFactory Air MAIN',
        PlatoonTemplate = 'EngineerBuilder',
        Priority = 17880,
        PriorityFunction = OWPlusFactoryTargetsMod.OWPlusMultiFactoryPriority(17880),
        DelayEqualBuildPlattons = {'Factories', 5},
        BuilderConditions = {
            { UCBC, 'CheckBuildPlattonDelay', { 'Factories' } },
            { EBC,  'GreaterThanEconStorageRatio', { 0.01, 0.01 } },
            { EBC,  'GreaterThanEconIncome', { 0.8, 0.1 } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesAtLeast', { 'MAIN', 1, 'land', 'MultiFactory Air MAIN' } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesBelowTarget', { 'MAIN', 'air', 'MultiFactory Air MAIN' } },
            { OWPlusFactoryTargetsFile, 'OWPlusFactoriesNotBuilding', { 'MAIN', 'air', 'MultiFactory MAIN' } },
        },
        BuilderType = 'Any',
        BuilderData = {
            Construction = {
                Location = 'LocationType',
                BuildStructures = { 'T1AirFactory' },
            }
        },
    },
}

-- ===========================================================================
-- OWPlus Factory Builders RECOVER — rimpiazza 'U1 Factory Builders RECOVER' di Uveso
--
-- I builder RECOVER di Uveso usano FACTORY * LAND - SUPPORTFACTORY e hanno
-- priorità 19300. Questo crea un loop identico al bug -SUPPORTFACTORY:
-- ogni upgrade T1→support abbassa il count HQ a 0, il RECOVER ricostruisce
-- immediatamente una T1 (19300 > 15500), che viene aggiornata, e così via.
--
-- Soluzione: contare TUTTE le fabbriche (HQ + support) senza esclusioni.
-- Cap a 1: basta per ricostruire se l'AI perde l'unica fabbrica in battaglia.
-- I builder normali portano poi al cap desiderato (5 land, 4 air).
-- ===========================================================================
BuilderGroup {
    BuilderGroupName = 'OWPlus Factory Builders RECOVER',
    BuildersType = 'EngineerBuilder',

    Builder {
        BuilderName = 'OWPlus Land Factory RECOVER',
        PlatoonTemplate = 'EngineerBuilder',
        Priority = 19300,
        DelayEqualBuildPlattons = {'Factories', 5},
        BuilderConditions = {
            { UCBC, 'CheckBuildPlattonDelay', { 'Factories' } },
            { UCBC, 'HaveLessThanUnitsWithCategory', { 1,
                categories.STRUCTURE * categories.FACTORY * categories.LAND } },
            { UCBC, 'HaveLessThanUnitsInCategoryBeingBuilt', { 1,
                categories.STRUCTURE * categories.FACTORY * categories.LAND * categories.TECH1 } },
        },
        BuilderType = 'Any',
        BuilderData = {
            Location = 'LocationType',
            Construction = {
                BuildClose = false,
                AdjacencyCategory = categories.MASSEXTRACTION * (categories.TECH3 + categories.TECH2 + categories.TECH1),
                LocationType = 'LocationType',
                BuildStructures = { 'T1LandFactory' },
            }
        },
    },

    Builder {
        BuilderName = 'OWPlus Land Factory RECOVER Commander',
        PlatoonTemplate = 'CommanderBuilder',
        Priority = 19300,
        DelayEqualBuildPlattons = {'Factories', 5},
        BuilderConditions = {
            { UCBC, 'CheckBuildPlattonDelay', { 'Factories' } },
            { UCBC, 'HaveLessThanUnitsWithCategory', { 1,
                categories.STRUCTURE * categories.FACTORY * categories.LAND } },
            { UCBC, 'HaveLessThanUnitsInCategoryBeingBuilt', { 1,
                categories.STRUCTURE * categories.FACTORY * categories.LAND * categories.TECH1 } },
        },
        BuilderType = 'Any',
        BuilderData = {
            Location = 'LocationType',
            Construction = {
                BuildClose = false,
                AdjacencyCategory = categories.MASSEXTRACTION * (categories.TECH3 + categories.TECH2 + categories.TECH1),
                LocationType = 'LocationType',
                BuildStructures = { 'T1LandFactory' },
            }
        },
    },

    Builder {
        BuilderName = 'OWPlus Air Factory RECOVER',
        PlatoonTemplate = 'EngineerBuilder',
        Priority = 19300,
        DelayEqualBuildPlattons = {'Factories', 5},
        BuilderConditions = {
            { UCBC, 'CheckBuildPlattonDelay', { 'Factories' } },
            { UCBC, 'HaveLessThanUnitsWithCategory', { 1,
                categories.STRUCTURE * categories.FACTORY * categories.AIR } },
            { UCBC, 'HaveLessThanUnitsInCategoryBeingBuilt', { 1,
                categories.STRUCTURE * categories.FACTORY * categories.AIR * categories.TECH1 } },
            -- Sess.114 (B34 passo 1): "nessuna fabbrica aerea" e' vero anche a inizio partita, quindi questo RECOVER ordinava la prima fabbrica aerea
            -- (19300, sopra gli estrattori degli ingegneri) con la massa iniziale
            { OWPlusFactoryTargetsFile, 'OWPlusOpeningMassReady', { 'Air Factory RECOVER' } },
        },
        BuilderType = 'Any',
        BuilderData = {
            Location = 'LocationType',
            Construction = {
                LocationType = 'LocationType',
                BuildStructures = { 'T1AirFactory' },
            }
        },
    },
}
