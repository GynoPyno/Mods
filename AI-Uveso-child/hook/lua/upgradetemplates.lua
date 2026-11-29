-- Sess.98 (bis): registra i path di upgrade mancanti in Jaggeds Infrastructure
-- Pack nella tabella nativa StructureUpgradeTemplates. Verificato leggendo
-- Jaggeds_Infrastructure_Pack/hook/units/*.bp: Jaggeds imposta GIA' da solo
-- Economy.BuildableCategory + General.UpgradesTo per estrattori, magazzini
-- massa ed energia (T1->T2->T3, tutte le fazioni) -- quindi CanBuild()
-- funziona (upgrade manuale da giocatore umano ok). MA non registra MAI
-- questi path in StructureUpgradeTemplates -- tabella separata, usata solo
-- da aiBrain:FindUpgradeBP() (l'AI, non il click umano). Senza questa entry
-- l'AI non trova mai l'ID di destinazione, anche se CanBuild sarebbe vero.
-- Confermato dal log ripetuto "Can't find StructureUpgradeTemplate for
-- structure: ueb1106/ueb1302" nonostante 56 magazzini T1 e centinaia di
-- estrattori T3 disponibili. Stesso meccanismo gia' risolto per il
-- generatore energia T4 (mod nostra) in
-- EnergyTierExpansion-child/hook/lua/upgradetemplates.lua.
--
-- Nessun file .bp aggiuntivo necessario qui (a differenza del tentativo
-- iniziale con units/ueb1302/*): Jaggeds fornisce gia' tutto, un nostro
-- BuildableCategory/UpgradesTo duplicato avrebbe solo rischiato di
-- sovrascrivere silenziosamente il BuildRate di Jaggeds (50) col nostro (20).
--
-- Indice fazione (verificato su /lua/upgradetemplates.lua nativo estratto):
-- 1=UEF, 2=Aeon, 3=Cybran, 4=Seraphim.
LOG('[AI-Uveso-child] upgradetemplates.lua: OK, registro upgrade path mancanti Jaggeds (estrattori + magazzini massa/energia) in StructureUpgradeTemplates')

-- Sess.105 (2026-11-29): CAUSA PROBABILE di "nessun estrattore T4 / magazzino T4 / generatore mai ordinato dall'IA" e del
-- 50% di righe "Can't find StructureUpgradeTemplate" nel log: OrbitalWarsMod/hook/lua/upgradetemplates.lua RIASSEGNA
-- 'UnitUpgradeTemplates = {...}' e 'StructureUpgradeTemplates = {...}' (assegnazione, non table.insert) ed e' applicato
-- DOPO questa child mod (ordine degli hook nel log: ... ai-uveso-child, poi orbitalwarsmod): tutte le righe inserite prima
-- vanno perse. Le righe sono quindi in una tabella dati + una funzione IDEMPOTENTE 'OWPlusEnsureUpgradeTemplates', chiamata
-- sia al caricamento (qui sotto) sia al PRIMO USO a partita avviata (hook/lua/platoon.lua): se la tabella del modulo e'
-- cambiata (identita' diversa dall'ultima controllata) rimette le righe mancanti. Funzione e tabella restano campi del modulo.
-- Rollback: OWPlusUpgradeTemplateEnsureDisabled = true in OWPlusFactoryTargets.lua (la funzione non viene piu' chiamata a partita avviata).
-- Estrattori massa T3->T4 (unita' sperimentale ueb1402 & co.); magazzini massa T1->T2->T3 e energia T1->T2->T3 (catene
-- Jaggeds euebmst2/3, euebest2/3 & co.); magazzino ibrido Massa+Energia T4 (bab1106/beb1106/brb1106/bsb1106), ultimo
-- gradino della catena magazzini massa (builder 'OWPlus Mass Storage Upgrade T4' da sess.97).
OWPlusUpgradeRows = {
    [1] = { {'ueb1302', 'ueb1402'}, {'ueb1106', 'euebmst2'}, {'euebmst2', 'euebmst3'}, {'ueb1105', 'euebest2'}, {'euebest2', 'euebest3'}, {'euebmst3', 'beb1106'} }, -- UEF
    [2] = { {'uab1302', 'uab1402'}, {'uab1106', 'euabmst2'}, {'euabmst2', 'euabmst3'}, {'uab1105', 'euabest2'}, {'euabest2', 'euabest3'}, {'euabmst3', 'bab1106'} }, -- Aeon
    [3] = { {'urb1302', 'urb1402'}, {'urb1106', 'eurbmst2'}, {'eurbmst2', 'eurbmst3'}, {'urb1105', 'eurbest2'}, {'eurbest2', 'eurbest3'}, {'eurbmst3', 'brb1106'} }, -- Cybran
    [4] = { {'xsb1302', 'xsb1402'}, {'xsb1106', 'exsbmst2'}, {'exsbmst2', 'exsbmst3'}, {'xsb1105', 'exsbest2'}, {'exsbest2', 'exsbest3'}, {'exsbmst3', 'bsb1106'} }, -- Seraphim
}
-- ATTENZIONE: i moduli FAF sono in modalita' rigida: LEGGERE un global mai assegnato (o assegnato a nil) da' errore
-- "access to nonexistent global variable" e blocca l'import a cascata. Per questo lo stato sta in una TABELLA (campo mancante = nil, ok).
OWPlusUpgradeTemplatesState = { ref = false }

-- Ritorna quante righe ha dovuto inserire (0 = tabella gia' completa o gia' controllata).
function OWPlusEnsureUpgradeTemplates(who)
    local tbl = StructureUpgradeTemplates
    if OWPlusUpgradeTemplatesState.ref == tbl then
        return 0
    end
    local added = 0
    local present = 0
    for fi, rows in ipairs(OWPlusUpgradeRows) do
        local family = tbl[fi]
        if family then
            for _, row in ipairs(rows) do
                local found = false
                for _, e in ipairs(family) do
                    if e[1] == row[1] and e[2] == row[2] then
                        found = true
                        break
                    end
                end
                if found then
                    present = present + 1
                else
                    table.insert(family, { row[1], row[2] })
                    added = added + 1
                end
            end
        end
    end
    OWPlusUpgradeTemplatesState.ref = tbl
    LOG('[OWPlus-UPGTEMPL] OWPlusEnsureUpgradeTemplates(' .. tostring(who) .. '): OK, righe da ripristinare ' .. tostring(added) .. ', gia presenti ' .. tostring(present)
        .. ((added > 0 and who ~= 'caricamento') and ' (la tabella era stata riassegnata da un\'altra mod dopo il nostro hook)' or ''))
    return added
end

OWPlusEnsureUpgradeTemplates('caricamento')
