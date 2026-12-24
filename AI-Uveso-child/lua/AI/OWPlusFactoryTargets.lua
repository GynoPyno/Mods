-- OWPlusFactoryTargets.lua
--
-- Sess.100 parte 9 (piano fabbriche, approvato dall'utente): obiettivi di fabbriche PER BASE
-- (MAIN, angoli della X, avamposti) e censimento FISICO delle fabbriche per base.
--
-- Perche' esiste: i conteggi nativi (HaveLessThanUnitsWithCategory & co.) sono GLOBALI e le
-- finestre esatte di OWPlus Dispersed Base (es. "terra totali == 1") saltano appena MAIN o gli
-- avamposti aggiungono fabbriche. Qui ogni fabbrica viva viene assegnata alla base PIU' VICINA
-- tra MAIN, le sotto-basi diagonali e gli avamposti rivendicati (aiBrain.OWPlusSubBases), e i
-- builder confrontano il conteggio della PROPRIA base con l'obiettivo.
--
-- Robustezza (nessun limite di raggio nell'assegnazione): ogni fabbrica viene contata in
-- esattamente UNA base, quindi il totale costruibile e' limitato dalla somma degli obiettivi.
-- Un errore di attribuzione puo' solo far costruire MENO fabbriche (mai un ciclo infinito).
--
-- Determinismo (regola 38t, desync lockstep): nessuna dipendenza dall'ordine di pairs() su
-- tabelle con chiavi-oggetto; le chiavi delle basi sono ordinate alfabeticamente e a parita' di
-- distanza vince la prima in ordine (MAIN, poi chiavi ordinate).
--
-- ROLLBACK: OWPlusMultiFactoryDisabled = true riporta esattamente il comportamento precedente
-- (builder nuovi a priorita' 0, vecchi builder degli angoli riattivati, ricetta avamposto
-- {T1LandFactory}, nessun gruppo produzione aria avamposto).

local categories = categories

-- Interruttore unico (checklist-sviluppo.md sez.2: sistema centrale, flag richiesto/concordato).
OWPlusMultiFactoryDisabled = false

-- Sess.100 parte 12: produzione di terra di MAIN dal catalogo avamposti ('OWPlus Main Land
-- Production'). true = rollback: catalogo spento, tornano i 5 builder vanilla 'OWPlus Land T2T3'.
OWPlusMainCatalogProductionDisabled = false

-- Sess.101 (decisione utente 2026-10-14): produzione AEREA dal catalogo vanilla + moddate
-- (OWPlusAirCatalog.lua) a MAIN e agli avamposti, con ripartizione caccia/attacco al suolo adattiva
-- e pattuglia degli aerei in attesa. true = rollback: catalogo, scaglioni e pattuglia spenti,
-- tornano i builder aerei nativi 'U123 Air Builders ADAPTIVE' a MAIN e gli 8 template vanilla
-- agli avamposti.
OWPlusAirCatalogDisabled = false

-- Sess.102 (decisioni utente 2026-10-15/16, approccio A): NAVALE dal catalogo vanilla + moddate
-- (OWPlusNavalCatalog.lua) a MAIN e nelle basi navali Overwhelm+ (template OWPlusExpansionNaval,
-- tetto 2 basi navali), cantieri distanziati di almeno 32, plotoni d'attacco a lotti per base.
-- true = rollback: niente basi navali nostre, cantieri piazzati da Uveso, tornano i builder e i
-- former navali nativi.
OWPlusNavalCatalogDisabled = false

-- Sess.103 (feedback utente 2026-10-16: i plotoni di caccia tiravano dritto verso la base nemica
-- incrociando i caccia nemici senza reagire): i plotoni di caccia di MAIN ('OWPlus Air Formers')
-- inseguono per primi gli aerei nemici, con attacco in movimento, e interrompono il viaggio quando
-- incontrano aerei nemici (hook/lua/platoon.lua, MoveDirect/MovePath). true = rollback ai dati di prima.
OWPlusAirInterceptDisabled = false

-- Sess.103 (feedback utente: navi "un pochino piu' aggressive"): plotoni di superficie da 6 navi
-- invece di 10 e sblocco dei plotoni navali fermi da piu' di 2 minuti senza nemici vicini
-- (OWPlusNavalCatalog.lua, OWPlusNavalStallWatcher). true = rollback (soglia 10, nessuno sblocco).
OWPlusNavalAggressionDisabled = false

-- Sess.104 (Consegna E1, misurato su 'meridian_strike': 400-680 unita' di terra ferme per IA, partita crashata
-- a 35 min): gli avamposti producevano unita' di terra anche con il nemico irraggiungibile via terra. Ora i 172
-- builder di 'OWPlus Outpost Production' hanno la condizione 'OWPlusLandProductionAllowed' (verdetto di
-- raggiungibilita' per base + tetto di sicurezza, OWPlusLandReach.lua): terra pura solo se 'Land', anfibie/hover
-- anche se 'Amphibious'. true = rollback (la condizione risponde sempre vero, come prima).
OWPlusLandReachGateDisabled = false

-- Sess.105 (log del test con gli amici 22-29/11): "Can't find StructureUpgradeTemplate" era il 50% delle righe del log
-- (209.948 su 422.102) e l'IA non ordinava MAI potenziamenti di estrattori, magazzini e generatori (solo fabbriche e difese).
-- Causa probabile: OrbitalWarsMod riassegna StructureUpgradeTemplates dopo il nostro hook. Due flag, entrambi true = rollback:
--  OWPlusUpgradeTemplateEnsureDisabled: non rimette le righe mancanti al primo uso (hook/lua/platoon.lua,
--      OWPlusEnsureTemplatesAtUse; funzione in hook/lua/upgradetemplates.lua). Resta comunque l'inserimento al caricamento.
--  OWPlusUpgradeWarnThrottleDisabled: un AIWarn per ogni scansione, come prima (invece di una riga ogni 300 s per tipo).
OWPlusUpgradeTemplateEnsureDisabled = false
OWPlusUpgradeWarnThrottleDisabled = false

-- Sess.105 (E3, avamposti navali; log 22-29/11: 88-104 difese per avamposto, plotoni navali fermi 5-14 min):
--  OWPlusNavalOutpostDefenseCap: tetto TOTALE di difese (tutti i tier, tutti i tipi) possedute + in coda per ogni avamposto
--      navale; la coda non accoda piu' cio' che e' gia' in coda (doppioni). true su ...CapDisabled = come prima.
--  OWPlusNavalDefenseClearance: distanza minima di una difesa da qualsiasi cantiere navale (corsie d'uscita libere);
--      ...ClearanceDisabled = true -> posizionamento come prima.
--  OWPlusNavalStallRepositionDisabled: true = il watcher dei plotoni navali fermi su cella senza etichetta Water non li sposta.
OWPlusNavalOutpostDefenseCap = 24
OWPlusNavalOutpostDefenseCapDisabled = false
OWPlusNavalDefenseClearance = 16
OWPlusNavalDefenseClearanceDisabled = false
OWPlusNavalStallRepositionDisabled = false

-- Sess.106 (economia, 30/11; Conoscenze_AI_54 §54.68): nel 28192146 i primi 4 T3->T4 in parallelo (tetto 5) hanno fatto passare l'energia
-- dal 98% a 0% in 15 s e sotto il 10% per 3 minuti: il T4 Jaggeds ha mantenimento 750 energia/s contro 54 del T3 e nessuno li mette in
-- pausa. Decisione dell'utente: tetto di parallelismo piu' basso (non il gate sul margine di energia).
--  OWPlusT4ParallelCap: numero massimo di estrattori T3->T4 in potenziamento nello stesso momento (era 5).
--  OWPlusT4ParallelCapDisabled: true = rollback al tetto 5 di prima (hook/lua/platoon.lua, OWPlusExtractorUpgrade).
OWPlusT4ParallelCap = 2
OWPlusT4ParallelCapDisabled = false

-- Sess.107 (B19/B22, partita 28238846 dell'08/12, decisione dell'utente 09/12): i plotoni di claim di OWPlusDispersedBuildAI non
-- sciolgono mai lo slot InstanceCount (6) sul percorso di successo: da 28,5 min i claim erano fermi con 6/6 (plotone piu' vecchio da
-- 2.100 s). Il rilascio dello slot sblocca i claim, quindi serve un tetto esplicito di avamposti (oggi se ne tengono 9 su 39 slot).
--  OWPlusClaimSlotReleaseDisabled: true = rollback, nessun rilascio dello slot (come prima). Solo per gli avamposti OUT#.
--  OWPlusOutpostCap: numero massimo di avamposti OUT# rivendicati insieme per armata (conta aiBrain.OWPlusOutpostClaimed).
--  OWPlusOutpostCapDisabled: true = nessun tetto (come prima).
OWPlusClaimSlotReleaseDisabled = false
OWPlusOutpostCap = 12
OWPlusOutpostCapDisabled = false

-- Sess.108 (energia, log 28254609/28254930/28258307 del 12-13/12, decisioni dell'utente 13/12; Conoscenze_AI_54 §54.70):
-- (1) Magazzini energia T2/T3 Jaggeds: a 6-9,5 min in tutte e tre le partite un magazzino da 15.000-67.500 energia partiva con
--     reddito di 390-900/s e lasciava l'energia a 0% per 1,5-3 min. Il ramo 'force' di OWPlusEnergyStorageAbsoluteGate era sempre vero
--     (cap = max(1, 20% di total) non supera mai total), quindi il gate "assoluto 40000 + ratio 80%" non filtrava niente.
--     OWPlusStorageForceRatioDisabled: true = rollback, il 'force' dei magazzini passa senza ratio (come prima). Vale solo per i
--     builder 'Energy Storage Upgrade T2/T3' (5° parametro true in OWPlus Economy Upgrade.lua), NON per il generatore T4.
--     Sess.109 (log 28260758/28260934 del 13/12, decisione dell'utente): il 'force' con ratio non basta con un magazzino pieno ma
--     piccolo (T3 a 8,4-8,7 min con 16.000-19.100 di scorta su un costo di 67.500; energia sotto il 10% per 0,9 e 2,1 min fra 4 e
--     15 min). Il builder 'Energy Storage Upgrade T3' passa 'off' come 5° parametro: niente 'force', solo assoluto 40000 + ratio
--     (stima grezza dai log: senza il T3 la capacita' arriva a 40.000 solo a 10,9-11,4 min, quindi il T3 parte ~3 min dopo, a ~11-12 min
--     invece che a 8,4-8,7; il +30.000 di capacita' del T3 arriva di conseguenza piu' tardi). Costi reali dall'override di
--     JaggedsInfrastructurePack-child: T2 15.000 (capacita' 15.000), T3 67.500 (capacita' 45.000). Il T2 tiene il 'force' con ratio
--     (fa crescere la capacita' iniziale 4.100).
--     OWPlusStorageT3ForceOffDisabled: true = rollback, il T3 torna al 'force' con ratio (Sess.108).
-- (2) Upgrade degli estrattori (OWPlusExtractorUpgrade, hook/lua/platoon.lua): il ramo "force senza eco sufficiente" non frenava mai
--     (28254609: energia a 0% per 22 min, T4 da 0 a 71; oltre i 22 min il 68-88% della richiesta in eccesso e' mantenimento dei T4
--     gia' costruiti). Freno: niente nuovo upgrade se (reddito - richiesta) di energia e' sotto il mantenimento del nuovo estrattore
--     E il magazzino energia e' sotto OWPlusExtractorEnergyBrakeStock. Gli upgrade gia' avviati proseguono.
--     OWPlusExtractorEnergyBrakeDisabled: true = rollback, nessun freno (come prima).
--     Mantenimento del NUOVO estrattore per livello di partenza (blueprint): TECH1->T2 ueb1202 = 9/s, TECH2->T3 ueb1302 = 54/s,
--     TECH3->T4 ueb1402 Jaggeds = 750/s. La funzione serve tutti e tre i salti (Sess.109: fino a prima TECH1 usava 54; il freno
--     di stanotte scattava quasi solo sui T1->T2, nessuna volta sui T3->T4).
OWPlusStorageForceRatioDisabled = false
OWPlusStorageT3ForceOffDisabled = false
OWPlusExtractorEnergyBrakeDisabled = false
OWPlusExtractorEnergyBrakeStock = 0.50
OWPlusExtractorUpkeepT2 = 9
OWPlusExtractorUpkeepT3 = 54
OWPlusExtractorUpkeepT4 = 750

-- Sess.110 (E2-1, trasporti): ogni claim di avamposto usa a turno M1 (OWPlusTransportUnit, navetta nostra) e M3 (FAF
-- Transportutilities.SendPlatoonWithTransports) per confrontarli nella stessa partita; una riga '[OWPlus-TRASPORTO]' per tentativo e un
-- riepilogo ogni 10 (OWPlusTransportUtils.lua, OWPlusClaimTransport). M3 crea e usa il TransportPool di FAF: i builder che contano i
-- trasporti con PoolLessAtLocation (solo ArmyPool) li vedono come zero e la flotta puo' crescere fino ai tetti totali (12 la nostra scorta,
-- 10 Uveso), i trasporti sotto il 30% di vita vengono eliminati al rientro (TransportReturnToBase) e rientrano alla base attiva piu' vicina
-- (FindClosestBuilderManagerPosition conta anche gli OUT#), non per forza a MAIN, dove M1 cerca (raggio 200): da dichiarare nei risultati.
-- Lo sweep automatico di FAF (CheckTransportPool) resta spento con una sentinella in aiBrain.CheckTransportPoolThread.
-- OWPlusTransportTrialDisabled: true = rollback, tutti i claim usano solo M1 (come prima; le righe di log restano).
-- Sess.111: ACCESO (true) dopo il primo OWTEST. M3 non ha trasportato nessuno (11 tentativi su 11 chiusi in 2 s con 'true'): con l'hook di
-- Uveso su GetMostRestrictiveLayer l'ingegnere (AmphibiousFloating) prende il layer 'Hover', M3 salta il blocco 'Land'/'Amphibious'
-- (Transportutilities.lua:945) e ritorna PlatoonExists (riga 1257). Tornare a false solo dopo la correzione del layer (piano E2-1b).
OWPlusTransportTrialDisabled = true

-- Sess.111 (E2-3, navetta d'assalto): un plotone d'attacco di avamposto puo' salire sui trasporti (M1 esteso, OWPlusAssaultTransport.lua),
-- atterrare vicino al bersaglio in un punto con poca contraerea e proseguire a piedi. Vola quando l'avamposto non ha un percorso via terra
-- (verdetto E1 'None'/'Amphibious') oppure per quota tattica (un solo assalto in volo per armata, capacita' di trasporto pronta). Qualunque
-- fallimento ricade sul lancio a piedi di prima. I trasporti d'assalto li costruisce la fabbrica aerea dell'avamposto (gruppo
-- 'OWPlus Outpost Assault Transport') e restano marcati col suo avamposto.
-- OWPlusAssaultTransportDisabled: true = rollback, tutto a piedi come prima (builder dei trasporti d'assalto inerti, nessun marchio).
-- OWPlusAssaultTacticalPercent: probabilita' (1-100) che un lancio con percorso via terra voli, se ci sono i requisiti.
-- OWPlusAssaultForceNoPath: true = SOLO PER PROVA, ogni lancio e' trattato come "senza percorso" (su total_open_war il caso obbligatorio non scatta mai).
-- OWPLUS_ASSAULT_DIAG_ENABLED: true = righe di diagnostica per fase ('[OWPlus-ASSALTO]'); a false a indagine chiusa (mai cancellare).
-- Sess.112: ACCESA (false) per decisione dell'utente (21/12 sera), per la prova dal vivo con gli amici (stesso valore per tutti). La meccanica funziona
-- (carico, volo, sbarco, rientro, consegna del plotone), ma nei due OWTEST del 21/12, PRIMA della rotta sicura, i voli senza scorta e senza controllo della
-- contraerea lungo la rotta muoiono: partita A (volo forzato) 3 navette riuscite su 15, 87 unita' morte su 98 caricate, 28 trasporti persi su 37 prodotti;
-- partita B (quota tattica 50%) 0 riuscite su 6, 48 unita' e 13 trasporti persi. La rotta sicura (E2-3b) e' in questo codice ma non e' mai girata in una
-- partita vera: la prova dal vivo e' la sua prima volta (righe '[OWPlus-ASSALTO]' nel log). Con true = rollback: nessun marchio, nessun builder d'assalto
-- attivo, lancio a piedi come prima.
OWPlusAssaultTransportDisabled = false
OWPlusAssaultTacticalPercent = 50
OWPlusAssaultForceNoPath = false
-- Sess.111 (E2-3b, rotta sicura): prima del volo la minaccia antiaerea si legge LUNGO la rotta con la mappa di calore di Uveso (celle da 28, stessa griglia
-- degli 'Air Path Node'); retta calda -> fino a due strade sui punti di Uveso (pesi 1000 e 10000); nessuna strada sotto soglia -> vedi
-- OWPlusAssaultRouteTryAnyway. OWPlusAssaultRouteCheckDisabled: true = rollback, volo diretto senza controllo (come il 21/12, quando 3 navette su 15 sono riuscite).
-- OWPlusAssaultRouteThreatPerTransport: soglia di minaccia 'Air' per trasporto (2 trasporti = 8); valore iniziale permissivo, da calibrare sui log.
OWPlusAssaultRouteCheckDisabled = false
OWPlusAssaultRouteThreatPerTransport = 4
-- Sess.114 (E2-3c), dai log della prova dal vivo del 21/12 (4 navette riuscite su 12, 21 trasporti persi, 17 dove la mappa di calore leggeva 0):
-- OWPlusAssaultRouteReach: portata antiaerea in unita' di distanza (SAM 60, torrette e flak 44). Ogni punto della rotta legge la minaccia massima delle celle
--   a questa portata, non solo della propria. 0 = rollback, lettura della sola cella.
-- OWPlusAssaultRouteTryAnyway: true = se nessuna strada e' sotto soglia si vola lo stesso sulla meno esposta ("ci tenta comunque", decisione dell'utente
--   del 22/12: i voli si aggiungono agli attacchi a piedi, le perdite sono accettate). false = rollback, il plotone parte a piedi.
-- OWPlusAssaultFleetBorrowRadius: un avamposto puo' usare i trasporti d'assalto liberi di altri avamposti entro questa distanza. 0 = rollback, solo i propri.
OWPlusAssaultRouteReach = 60
OWPlusAssaultRouteTryAnyway = true
OWPlusAssaultFleetBorrowRadius = 500
-- Sess.115 (decisione dell'utente, 23/12): navette d'assalto in corso insieme per armata, quando c'e' un percorso via terra (quota tattica). 1 = rollback, come prima.
-- Passo provvisorio: in backlog la quota di attacchi con trasporto (fino al 60%, minimo 20% con molta contraerea nemica).
OWPlusAssaultMaxShuttles = 2
OWPLUS_ASSAULT_DIAG_ENABLED = true

-- Un solo punto di decisione per il tetto: lo usano la condizione del builder (OWPlusHasUnclaimedOutpost, OWPlusLogConditions.lua) e il
-- piano (OWPlusDispersedBuildAI, hook/lua/platoon.lua), che e' l'autorita': le condizioni girano in un thread con cache e piu' plotoni
-- possono partire insieme. Ritorna (raggiunto, conteggio).
function OWPlusOutpostCapReached(aiBrain)
    local count = 0
    local claimed = aiBrain and aiBrain.OWPlusOutpostClaimed
    if claimed then
        for slotKey, isClaimed in claimed do
            if isClaimed and string.sub(slotKey, 1, 3) == 'OUT' then
                count = count + 1
            end
        end
    end
    if OWPlusOutpostCapDisabled then
        return false, count
    end
    return count >= OWPlusOutpostCap, count
end

-- Sess.103 (misurato con [OWPlus-UPGDIAG], Conoscenze_AI_54 §54.50): le BuilderConditions di
-- OWPlusLogConditions.lua le esegue un thread in background con cache, quindi la rivendicazione
-- dentro una condizione non era mai sincrona con la formazione del plotone (19% di plotoni formati).
-- Ora i potenziamenti di fabbriche e difese degli avamposti si decidono DENTRO il piano
-- (UnitUpgradeAI -> OWPlusOutpostUpgradeInPlan, hook/lua/platoon.lua), e per le difese si legge
-- anche General.UpgradesTo. true = rollback alla rivendicazione nelle condizioni.
OWPlusUpgradeClaimInPlanDisabled = false

-- Sess.106 (richiesta utente: le diagnostiche non si cancellano, si spengono con un flag): diagnostiche temporanee di
-- indagini chiuse o sospese. false = spente (nessun LOG, nessun thread); true = come prima. Nessuna cambia il comportamento.
--  OWPLUS_UPG_DIAG_ENABLED:     [OWPlus-UPGDIAG] potenziamenti delle fabbriche degli avamposti (hook/lua/platoon.lua UnitUpgradeAI,
--                               OWPlusLogConditions.lua OWPlusClaimFactoryUpgrade). Indagine chiusa: riga 74, Conoscenze_AI_54 §54.50.
--  OWPLUS_PLATOON_DIAG_ENABLED: [OWPlus-DIAG-PLATOON] avvio e merge dei batch terra (hook/lua/platoon.lua HeroFightPlatoon,
--                               hook/lua/AI/aiutilities.lua MergeWithNearbyStatePlatoons).
--  OWPLUS_LANDIDLE_DIAG_ENABLED: [OWPlus-DIAG-LandIdle] composizione delle unita' di terra ferme nell'ArmyPool (B31: chi sono, che
--                               movimento hanno, a che distanza dalla partenza; hook/lua/sim/PlatoonFormManager.lua). Una riga ogni 60 s per IA.
-- La diagnostica navale e quella aerea hanno il loro flag in OWPlusNavalDiag.lua e OWPlusAirDiag.lua.
-- Sess.114 (B34 "le due partite", passo 1: apertura; Conoscenze_AI_55 §55.9). Partita 28302840: il comandante costruisce i primi estrattori solo con un
-- giacimento entro 12 dalla partenza (limite di Uveso), su adaptive_kusoge stanno a 14: la massa iniziale e' finita in fabbriche ed energia, a 1:00 il
-- magazzino era vuoto (1/s contro 41/s richiesti), primo estrattore a 4:30 e primo attacco a 11:41 (3:39 su una mappa con i giacimenti a 10).
-- OWPlusOpeningFixDisabled: true = rollback (raggio 12, due estrattori, nessuna attesa).
-- OWPlusOpeningMassRadius / OWPlusOpeningMassCount: raggio e numero di estrattori che il comandante costruisce per primi ('UC Mass 12').
-- OWPlusOpeningGateSeconds: la prima fabbrica aerea e gli idrocarburi aspettano due estrattori FINITI, al massimo fino a questo istante di gioco.
OWPlusOpeningFixDisabled = false
OWPlusOpeningMassRadius = 20
OWPlusOpeningMassCount = 4
OWPlusOpeningGateSeconds = 300

-- Raggio e numero di estrattori del comandante: si leggono al caricamento dei builder (OWPlus Override Base Mass.lua).
function OWPlusOpeningMassSettings()
    if OWPlusOpeningFixDisabled then
        return 12, 2
    end
    return OWPlusOpeningMassRadius, OWPlusOpeningMassCount
end

-- Condizione dei builder: la massa di apertura c'e'? Una volta vera resta vera (perdere gli estrattori piu' tardi non deve bloccare il recupero della
-- fabbrica aerea). Il tempo massimo serve alle mappe senza giacimenti vicini.
function OWPlusOpeningMassReady(aiBrain, label)
    if OWPlusOpeningFixDisabled or aiBrain.OWPlusOpeningMassDone then
        return true
    end
    local now = GetGameTimeSeconds()
    local built = table.getn(aiBrain:GetListOfUnits(categories.STRUCTURE * categories.MASSEXTRACTION, false, true) or {})
    if built >= 2 or now >= OWPlusOpeningGateSeconds then
        aiBrain.OWPlusOpeningMassDone = true
        LOG('[OWPlus-APERTURA] ' .. tostring(aiBrain.Nickname) .. ': OK, via libera a fabbrica aerea e idrocarburi (estrattori finiti=' .. built .. ', t=' .. math.floor(now)
            .. 's, chiesto da "' .. tostring(label) .. '")')
        return true
    end
    if not aiBrain.OWPlusOpeningLogAt or now - aiBrain.OWPlusOpeningLogAt >= 15 then
        aiBrain.OWPlusOpeningLogAt = now
        LOG('[OWPlus-APERTURA] ' .. tostring(aiBrain.Nickname) .. ': "' .. tostring(label) .. '" aspetta gli estrattori (finiti=' .. built .. '/2, t=' .. math.floor(now) .. 's)')
    end
    return false
end

-- Sess.115 (B34 passo 2: taglie degli attacchi di terra di MAIN; Valutazione_B34_due_partite.md). Fino a oggi: gruppi T1 da 3-6 e poi, dal T2, da 20-40.
--  Gruppi T1 (solo TECH1) da 6-10 fino a OWPlusAttackT1SwitchSeconds, poi da 10-16. Gruppi T2 (solo TECH2) da 12-20 per fascia di velocita', solo in fase 2
--  (OWPlusLandPhase: MAIN e angoli hanno una fabbrica di terra T2 e nessuna T3). I gruppi 20-30 e 30-40 restano com'erano.
-- OWPlusAttackSizesDisabled: true = rollback (torna 'OWPlus Land T1 Rush 3 6', gruppi nuovi spenti).
OWPlusAttackSizesDisabled = false
OWPlusAttackT1SwitchSeconds = 480

-- Sess.115 (B34 passo 3: permanenza in T1/T2). Misura: su 28238846 la prima fabbrica T2 (11:45) spegneva tutta la produzione T1 di MAIN mentre le altre fabbriche
-- erano ancora T1: unita' di terra da 57 a 11 in 2 minuti e mezzo, nessun attacco fino a 15:41. La prima fabbrica T3 arrivava a 16:00-17:45, ordinata
-- per economia ('1st Force'): '1st Enemy' non era scattato, quindi all'ordine probabilmente nessun nemico aveva una fabbrica T3.
-- OWPlusTierPaceDisabled: true = rollback (T1 spento alla prima fabbrica T2, T3 senza attesa). Le condizioni del T1 si scelgono al caricamento dei builder.
-- OWPlusT1FactoryShare: il T1 di MAIN continua finche' la quota di fabbriche di terra T2 o superiori (MAIN e angoli, finite) e' sotto questo valore; dalla prima
--   fabbrica T3 e' comunque spento (niente spam T1 a fine partita, richiesta dell'utente di sess.100).
-- OWPlusT3StartSeconds: da quando MAIN e avamposti possono ORDINARE una fabbrica T3. L'utente vuole la fabbrica FINITA non prima di 22 minuti (22/12): il lavoro e'
--   BuildTime 12000 / BuildRate 40 = 300 s diviso il moltiplicatore (3,7 a 21 minuti con 2,5 e +0,1 al minuto: ~80 s; nei log 131-166 s con la massa a zero).
--   Prima di allora solo se un nemico ha gia' una fabbrica T3 (OWPlusTier3Allowed, OWPlusLogConditions.lua).
OWPlusTierPaceDisabled = false
OWPlusT1FactoryShare = 0.5
OWPlusT3StartSeconds = 1260

-- Sess.115 (energia, OWTEST 23/12; Conoscenze_AI_55 §55.12). In ARMY_6 gli estrattori T4 sono saliti da 5 a 21 con il magazzino energia a 0% e quello di massa gia'
-- pieno: 750/s di mantenimento l'uno, 16.500/s su 25.000 di reddito. Il freno a margine (OWPlusExtractorEnergyBrake*) guarda reddito meno richiesta in quell'istante;
-- Uveso mette in pausa i costruttori, la richiesta oscilla e a tratti il freno lasciava passare. Anche il magazzino di massa T4 (100.000 energia) non guardava l'energia.
-- OWPlusEnergyFloor: sotto questa quota di magazzino energia niente NUOVI potenziamenti T2->T3 e T3->T4 degli estrattori ne' magazzini di massa T4, qualunque sia il
--   margine. T1->T2 non e' toccato (per lui resta il freno a margine). Era 0.30: nella quinta partita del 23/12 l'energia restava fra 30% e 50%, dove il freno a margine
--   lasciava passare (T4 da 4 a 33 con la massa piena). 0.50 (decisione dell'utente, 23/12) e' la quota sopra cui Uveso riattiva i costruttori in pausa.
-- OWPlusEnergyFloorDisabled: true = rollback.
OWPlusEnergyFloorDisabled = false
OWPlusEnergyFloor = 0.50

function OWPlusEnergyBelowFloor(aiBrain)
    if OWPlusEnergyFloorDisabled then
        return false
    end
    return aiBrain:GetEconomyStoredRatio('ENERGY') < OWPlusEnergyFloor
end

-- Sess.116 (energia, sette partite del 23/12): con la soglia al 50% l'energia non va piu' a zero, ma tre IA su sei restavano bloccate fra 27% e 50% per 3,5-9 minuti
-- con la massa piena e i costruttori fermi: 17-26 estrattori T4 (750/s l'uno) nati PRIMA dei generatori T3. Nelle altre IA i T4 erano altrettanti ma arrivavano dopo.
-- OWPlusT4ExtractorMinGenerators: quanti generatori T3 o superiori FINITI servono prima di avviare un potenziamento T3->T4 di un estrattore (gate in
--   OWPlusExtractorUpgrade, hook/lua/platoon.lua). Se i generatori muoiono il gate si richiude. T1->T2 e T2->T3 non sono toccati.
-- L'impianto su idrocarburi (xxb1302 BlackOps, TECH3, 3.000/s) NON conta: nella partita B7_1 c'era gia' in pieno stallo. I generatori T4 (xxb1401) hanno TECH3;
--   il Paragon ha solo EXPERIMENTAL.
-- OWPlusT4ExtractorGateDisabled: true = rollback.
OWPlusT4ExtractorGateDisabled = false
OWPlusT4ExtractorMinGenerators = 1

-- Ritorna: permesso (true/false), generatori contati, id del primo trovato
function OWPlusT4ExtractorAllowed(aiBrain)
    local generators = 0
    local firstId = nil
    local units = aiBrain:GetListOfUnits(categories.STRUCTURE * categories.ENERGYPRODUCTION * (categories.TECH3 + categories.EXPERIMENTAL) - categories.HYDROCARBON, false, false) or {}
    for _, u in units do
        if u and not u.Dead and u:GetFractionComplete() == 1 then
            generators = generators + 1
            firstId = firstId or u:GetUnitId()
        end
    end
    return OWPlusT4ExtractorGateDisabled or generators >= OWPlusT4ExtractorMinGenerators, generators, firstId
end

OWPLUS_UPG_DIAG_ENABLED = false
OWPLUS_PLATOON_DIAG_ENABLED = false
-- true SOLO per la prova della prossima partita (indagine B31 aperta): a indagine chiusa metterlo a false.
OWPLUS_LANDIDLE_DIAG_ENABLED = true
LOG('[OWPlus] OWPlusFactoryTargets: OK, diagnostiche UPGDIAG=' .. tostring(OWPLUS_UPG_DIAG_ENABLED) .. ' DIAG-PLATOON=' .. tostring(OWPLUS_PLATOON_DIAG_ENABLED) .. ' DIAG-LandIdle=' .. tostring(OWPLUS_LANDIDLE_DIAG_ENABLED) .. ' (false = spente) tetto T3->T4 in parallelo=' .. tostring(OWPlusT4ParallelCapDisabled and 5 or OWPlusT4ParallelCap) .. ' (OWPlusT4ParallelCapDisabled=' .. tostring(OWPlusT4ParallelCapDisabled) .. ') tetto avamposti=' .. tostring(OWPlusOutpostCapDisabled and 'nessuno' or OWPlusOutpostCap) .. ' (OWPlusOutpostCapDisabled=' .. tostring(OWPlusOutpostCapDisabled) .. ') rilascio slot claim=' .. tostring(not OWPlusClaimSlotReleaseDisabled) .. ' force magazzini energia con ratio=' .. tostring(not OWPlusStorageForceRatioDisabled) .. ' (OWPlusStorageForceRatioDisabled=' .. tostring(OWPlusStorageForceRatioDisabled) .. ') magazzino T3 senza force=' .. tostring(not OWPlusStorageT3ForceOffDisabled) .. ' (OWPlusStorageT3ForceOffDisabled=' .. tostring(OWPlusStorageT3ForceOffDisabled) .. ') freno energia estrattori=' .. tostring(not OWPlusExtractorEnergyBrakeDisabled) .. ' (OWPlusExtractorEnergyBrakeDisabled=' .. tostring(OWPlusExtractorEnergyBrakeDisabled) .. ', magazzino<' .. tostring(OWPlusExtractorEnergyBrakeStock) .. ', mantenimento T2/T3/T4=' .. tostring(OWPlusExtractorUpkeepT2) .. '/' .. tostring(OWPlusExtractorUpkeepT3) .. '/' .. tostring(OWPlusExtractorUpkeepT4) .. ')' .. ' confronto trasporti M1/M3=' .. tostring(not OWPlusTransportTrialDisabled) .. ' (OWPlusTransportTrialDisabled=' .. tostring(OWPlusTransportTrialDisabled) .. ')' .. ' navetta assalto=' .. tostring(not OWPlusAssaultTransportDisabled) .. ' (OWPlusAssaultTransportDisabled=' .. tostring(OWPlusAssaultTransportDisabled) .. ', quota tattica=' .. tostring(OWPlusAssaultTacticalPercent) .. '%, forza-senza-percorso=' .. tostring(OWPlusAssaultForceNoPath) .. ', diag=' .. tostring(OWPLUS_ASSAULT_DIAG_ENABLED) .. ')' .. ' rotta sicura=' .. tostring(not OWPlusAssaultRouteCheckDisabled) .. ' (OWPlusAssaultRouteCheckDisabled=' .. tostring(OWPlusAssaultRouteCheckDisabled) .. ', soglia=' .. tostring(OWPlusAssaultRouteThreatPerTransport) .. ' per trasporto, portata=' .. tostring(OWPlusAssaultRouteReach) .. ', forzata=' .. tostring(OWPlusAssaultRouteTryAnyway) .. ', prestito=' .. tostring(OWPlusAssaultFleetBorrowRadius) .. ')' .. ' apertura=' .. tostring(not OWPlusOpeningFixDisabled) .. ' (OWPlusOpeningFixDisabled=' .. tostring(OWPlusOpeningFixDisabled) .. ', raggio estrattori=' .. tostring(OWPlusOpeningMassRadius) .. ', numero=' .. tostring(OWPlusOpeningMassCount) .. ', attesa massima=' .. tostring(OWPlusOpeningGateSeconds) .. 's)' .. ' taglie attacchi=' .. tostring(not OWPlusAttackSizesDisabled) .. ' (OWPlusAttackSizesDisabled=' .. tostring(OWPlusAttackSizesDisabled) .. ', T1 grande da ' .. tostring(OWPlusAttackT1SwitchSeconds) .. 's)' .. ' permanenza T1/T2=' .. tostring(not OWPlusTierPaceDisabled) .. ' (OWPlusTierPaceDisabled=' .. tostring(OWPlusTierPaceDisabled) .. ', quota T1=' .. tostring(OWPlusT1FactoryShare) .. ', T3 da ' .. tostring(OWPlusT3StartSeconds) .. 's)' .. ' energia minima=' .. tostring(not OWPlusEnergyFloorDisabled) .. ' (OWPlusEnergyFloorDisabled=' .. tostring(OWPlusEnergyFloorDisabled) .. ', soglia=' .. tostring(OWPlusEnergyFloor) .. ')' .. ' navette per armata=' .. tostring(OWPlusAssaultMaxShuttles) .. ' estrattori T4 dopo generatori T3=' .. tostring(not OWPlusT4ExtractorGateDisabled) .. ' (OWPlusT4ExtractorGateDisabled=' .. tostring(OWPlusT4ExtractorGateDisabled) .. ', minimo=' .. tostring(OWPlusT4ExtractorMinGenerators) .. ')')

-- Obiettivi nuovi (decisione utente): MAIN 3 terra + 2 aria, angoli 2+1, avamposti 2+1.
local TARGETS = {
    MAIN    = { land = 3, air = 2 },
    CORNER  = { land = 2, air = 1 },
    OUTPOST = { land = 2, air = 1 },
}

-- Valori "come prima" quando il flag e' true (solo per il log/le condizioni; i builder nuovi
-- sono comunque disattivati dal flag).
local LEGACY_TARGETS = {
    MAIN    = { land = 2, air = 0 },
    CORNER  = { land = 0, air = 0 },
    OUTPOST = { land = 1, air = 0 },
}

-- Sess.101 (#99): escluse le fabbriche esterne delle unita' mobili ('<id>ef', EXTERNALFACTORYUNIT):
-- hanno STRUCTURE + FACTORY + il layer dell'unita' madre e verrebbero contate come fabbriche T3 della
-- base piu' vicina, facendo credere raggiunto l'obiettivo di fabbriche.
local LAND_FAC = categories.STRUCTURE * categories.FACTORY * categories.LAND - categories.EXTERNALFACTORYUNIT
local AIR_FAC  = categories.STRUCTURE * categories.FACTORY * categories.AIR - categories.EXTERNALFACTORYUNIT

local CENSUS_TTL_SECONDS = 1
local CENSUS_LOG_INTERVAL_SECONDS = 60
local COND_LOG_INTERVAL_SECONDS = 30

-- Ricetta iniziale avamposto (consumata al momento della generazione, vedi
-- OWPlusOutpostGenerator.lua / platoon.lua). Con il flag true: la vecchia ricetta a 1 fabbrica.
function OWPlusOutpostFactoryRecipe()
    if OWPlusMultiFactoryDisabled then
        return { 'T1LandFactory' }
    end
    local recipe = {}
    for i = 1, TARGETS.OUTPOST.land do
        table.insert(recipe, 'T1LandFactory')
    end
    for i = 1, TARGETS.OUTPOST.air do
        table.insert(recipe, 'T1AirFactory')
    end
    return recipe
end

-- Tipo di location dalla chiave: 'MAIN', 'CORNER' (BASE_NE/SE/SW/NW), 'OUTPOST' (OUT##), altro 'OTHER'.
function OWPlusFactoryKind(locationKey)
    if locationKey == 'MAIN' then
        return 'MAIN'
    end
    local prefix3 = string.sub(locationKey, 1, 3)
    if prefix3 == 'OUT' then
        return 'OUTPOST'
    end
    if string.sub(locationKey, 1, 5) == 'BASE_' then
        return 'CORNER'
    end
    return 'OTHER'
end

-- Obiettivo per una location. layer = 'land' | 'air'. nil se la location non ha obiettivo.
function OWPlusFactoryTarget(locationKey, layer)
    local kind = OWPlusFactoryKind(locationKey)
    local active = OWPlusMultiFactoryDisabled and LEGACY_TARGETS or TARGETS
    if active[kind] then
        return active[kind][layer]
    end
    return nil
end

-- Chiusure per PriorityFunction dei builder: 'nuovo' attivo solo col flag false, 'vecchio'
-- (finestre globali) attivo solo col flag true. Priority statico va comunque dichiarato nel Builder.
function OWPlusMultiFactoryPriority(base)
    return function(self, aiBrain)
        if OWPlusMultiFactoryDisabled then
            return 0
        end
        return base
    end
end

function OWPlusLegacyFactoryPriority(base)
    return function(self, aiBrain)
        if OWPlusMultiFactoryDisabled then
            return base
        end
        return 0
    end
end

-- Elenco delle basi candidate, in ordine deterministico: MAIN, poi le altre per chiave.
-- Avamposti: solo quelli davvero rivendicati (OWPlusSubBases contiene anche candidati mai
-- costruiti che cadono vicino agli angoli, vedi FactoryBuilderManager.lua sess.89).
local function OWPlusFactoryBases(aiBrain)
    local bases = {}
    local startX, startZ = aiBrain:GetArmyStartPos()
    table.insert(bases, { key = 'MAIN', kind = 'MAIN', x = startX, z = startZ })
    if aiBrain.OWPlusSubBases then
        local keys = {}
        for key, pos in aiBrain.OWPlusSubBases do
            local kind = OWPlusFactoryKind(key)
            if kind == 'OUTPOST' then
                if aiBrain.OWPlusOutpostClaimed and aiBrain.OWPlusOutpostClaimed[key] then
                    table.insert(keys, key)
                end
            else
                table.insert(keys, key)
            end
        end
        table.sort(keys)
        for _, key in keys do
            local pos = aiBrain.OWPlusSubBases[key]
            if pos then
                table.insert(bases, { key = key, kind = OWPlusFactoryKind(key), x = pos[1], z = pos[3] })
            end
        end
    end
    return bases
end

-- Chiave della base piu' vicina a un'unita' (stessa regola del censimento), o nil se non calcolabile.
-- Serve a scansioni a raggio (es. "fabbriche entro 20 dall'avamposto") che con 3 fabbriche per
-- avamposto e avamposti a 13-31 unita' l'uno dall'altro contano anche quelle dei vicini.
function OWPlusFactoryNearestBaseKey(aiBrain, unit)
    if not unit or unit.Dead then
        return nil
    end
    local pos = unit:GetPosition()
    local bestKey, bestDist
    for _, base in OWPlusFactoryBases(aiBrain) do
        local d = VDist2(pos[1], pos[3], base.x, base.z)
        if not bestDist or d < bestDist then
            bestDist = d
            bestKey = base.key
        end
    end
    return bestKey
end

local function OWPlusCensusLayer(aiBrain, bases, counts, layer, category, stats)
    for _, unit in aiBrain:GetListOfUnits(category, false) do
        if unit and not unit.Dead then
            local pos = unit:GetPosition()
            local bestBase, bestDist
            for _, base in bases do
                local d = VDist2(pos[1], pos[3], base.x, base.z)
                if not bestDist or d < bestDist then
                    bestDist = d
                    bestBase = base
                end
            end
            if bestBase then
                counts[bestBase.key][layer] = counts[bestBase.key][layer] + 1
                local complete = unit:GetFractionComplete() >= 1
                if not complete then
                    counts[bestBase.key].building[layer] = counts[bestBase.key].building[layer] + 1
                elseif layer == 'land' then
                    -- Sess.115 (B34): livello delle fabbriche di terra FINITE (durante un potenziamento la fabbrica nuova e' gia' nell'elenco, incompleta)
                    local tier = 1
                    if EntityCategoryContains(categories.TECH3 + categories.EXPERIMENTAL, unit) then
                        tier = 3
                    elseif EntityCategoryContains(categories.TECH2, unit) then
                        tier = 2
                    end
                    counts[bestBase.key].landTier[tier] = counts[bestBase.key].landTier[tier] + 1
                end
                -- Sess.100 parte 11 (sintomo utente: fabbriche ferme in base mentre altre producono): per ogni
                -- fabbrica COMPLETA di MAIN/angoli si tiene da quanto e' ferma (ne' produce ne' e' in upgrade).
                -- Il campo vive sull'unita' (si azzera da solo se produce/sale di tier) e serve solo al log.
                if complete and (bestBase.kind == 'MAIN' or bestBase.kind == 'CORNER') then
                    local now = GetGameTimeSeconds()
                    if unit:IsIdleState() and not unit:IsUnitState('Upgrading') then
                        unit.OWPlusIdleSince = unit.OWPlusIdleSince or now
                        if now - unit.OWPlusIdleSince >= 30 then
                            table.insert(counts[bestBase.key].idleList, tostring(unit.UnitId) .. ' ferma da ' .. string.format('%.0f', now - unit.OWPlusIdleSince) .. 's')
                        end
                    else
                        unit.OWPlusIdleSince = nil
                    end
                end
                -- Diagnostica: fabbrica d'avamposto gestita da un manager DIVERSO dal proprio (es. 'MAIN'):
                -- sintomo del furto/adozione sbagliata (regola 27), atteso 0.
                if bestBase.kind == 'OUTPOST' then
                    local fbm = unit.BuilderManagerData and unit.BuilderManagerData.FactoryBuildManager
                    if fbm and fbm.LocationType ~= bestBase.key then
                        counts[bestBase.key].wrongMgr = counts[bestBase.key].wrongMgr + 1
                    end
                end
                if bestDist > (stats.maxDist[bestBase.kind] or 0) then
                    stats.maxDist[bestBase.kind] = bestDist
                end
            end
        end
    end
end

local function OWPlusCensusLog(aiBrain, bases, counts, stats)
    local now = GetGameTimeSeconds()
    if aiBrain.OWPlusFactoryCensusLogTime and now - aiBrain.OWPlusFactoryCensusLogTime < CENSUS_LOG_INTERVAL_SECONDS then
        return
    end
    aiBrain.OWPlusFactoryCensusLogTime = now
    local main = counts['MAIN']
    local parts = { string.format('MAIN terra=%d aria=%d', main.land, main.air) }
    local outpostCount, outpostLand, outpostAir, outpostFull, outpostWrongMgr = 0, 0, 0, 0, 0
    for _, base in bases do
        local c = counts[base.key]
        if base.kind == 'CORNER' or base.kind == 'OTHER' then
            table.insert(parts, string.format('%s terra=%d aria=%d', base.key, c.land, c.air))
        elseif base.kind == 'OUTPOST' then
            outpostCount = outpostCount + 1
            outpostLand = outpostLand + c.land
            outpostAir = outpostAir + c.air
            outpostWrongMgr = outpostWrongMgr + c.wrongMgr
            if c.land >= TARGETS.OUTPOST.land and c.air >= TARGETS.OUTPOST.air then
                outpostFull = outpostFull + 1
            end
        end
    end
    table.insert(parts, string.format('avamposti=%d (terra=%d aria=%d, completi=%d, manager_errato=%d)', outpostCount, outpostLand, outpostAir, outpostFull, outpostWrongMgr))
    -- Sess.100 parte 12: fabbriche spaceship (Orbital Wars, categoria ORBITAL). Con il filtro
    -- CustomUnits (overwhelmplusai.lua) devono restare 0 per tutta la partita: verifica in game.
    if categories.ORBITAL then
        local orbitalFactories = aiBrain:GetListOfUnits(categories.STRUCTURE * categories.FACTORY * categories.ORBITAL, false) or {}
        table.insert(parts, 'spaceship=' .. table.getn(orbitalFactories))
        if table.getn(orbitalFactories) > 0 then
            local ids = {}
            for _, u in orbitalFactories do
                table.insert(ids, tostring(u.UnitId))
            end
            LOG('[OWPlus-SPACESHIP] [' .. tostring(aiBrain.Nickname) .. '] WARN: t=' .. string.format('%.0f', now) .. ' possiede '
                .. table.getn(orbitalFactories) .. ' fabbriche spaceship nonostante il filtro: ' .. table.concat(ids, ', '))
        end
    else
        table.insert(parts, 'spaceship=n/d (categoria ORBITAL assente)')
    end
    LOG('[OWPlus-FACTORY-CENSUS] [' .. tostring(aiBrain.Nickname) .. '] t=' .. string.format('%.0f', now) .. ' flag_disattivato=' .. tostring(OWPlusMultiFactoryDisabled)
        .. ' | ' .. table.concat(parts, ' | ')
        .. string.format(' | dist.max MAIN=%.0f angoli=%.0f avamposti=%.0f', stats.maxDist['MAIN'] or 0, stats.maxDist['CORNER'] or 0, stats.maxDist['OUTPOST'] or 0))
    -- Fabbriche complete di MAIN/angoli ferme da >= 30 s (id blueprint = tier e fazione: es. ueb0301 = T3 terra UEF)
    for _, base in bases do
        if (base.kind == 'MAIN' or base.kind == 'CORNER') and table.getn(counts[base.key].idleList) > 0 then
            LOG('[OWPlus-FACTORY-IDLE] [' .. tostring(aiBrain.Nickname) .. '] t=' .. string.format('%.0f', now) .. ' ' .. base.key .. ': '
                .. table.getn(counts[base.key].idleList) .. ' ferme -> ' .. table.concat(counts[base.key].idleList, ', '))
        end
    end
end

-- Censimento fisico per base, cachato ~1 s per brain. Ritorna
-- { [key] = { land=, air=, building = { land=, air= } } } (building = ancora in costruzione,
-- gia' incluse in land/air). Ogni fabbrica e' contata in UNA sola base (la piu' vicina).
function OWPlusFactoryCensus(aiBrain)
    local now = GetGameTimeSeconds()
    local cache = aiBrain.OWPlusFactoryCensusCache
    if cache and now - cache.time < CENSUS_TTL_SECONDS then
        return cache.counts
    end
    local bases = OWPlusFactoryBases(aiBrain)
    local counts = {}
    for _, base in bases do
        counts[base.key] = { land = 0, air = 0, wrongMgr = 0, building = { land = 0, air = 0 }, landTier = { 0, 0, 0 }, idleList = {} }
    end
    local stats = { maxDist = {} }
    OWPlusCensusLayer(aiBrain, bases, counts, 'land', LAND_FAC, stats)
    OWPlusCensusLayer(aiBrain, bases, counts, 'air', AIR_FAC, stats)
    aiBrain.OWPlusFactoryCensusCache = { time = now, counts = counts }
    OWPlusCensusLog(aiBrain, bases, counts, stats)
    return counts
end

-- Sess.115 (B34): fabbriche di terra finite di MAIN e angoli per livello (T1, T2, T3). Gli avamposti non contano: salgono di livello per conto loro e le
-- loro T1 terrebbero l'armata "in T1" per tutta la partita.
function OWPlusLandTiers(aiBrain)
    local t1, t2, t3 = 0, 0, 0
    for key, c in OWPlusFactoryCensus(aiBrain) do
        local kind = OWPlusFactoryKind(key)
        if kind == 'MAIN' or kind == 'CORNER' then
            t1 = t1 + c.landTier[1]
            t2 = t2 + c.landTier[2]
            t3 = t3 + c.landTier[3]
        end
    end
    return t1, t2, t3
end

-- Sess.115 (B34): fase di gioco della terra di MAIN. 1 = nessuna fabbrica T2, 2 = almeno una T2, 3 = almeno una T3. Non torna indietro (perdere una fabbrica
-- non deve riaprire i gruppi e la produzione della fase prima).
function OWPlusLandPhase(aiBrain)
    local phase = aiBrain.OWPlusLandPhaseNow
    if phase == 3 then
        return 3
    end
    local t1, t2, t3 = OWPlusLandTiers(aiBrain)
    local found = 1
    if t3 > 0 then
        found = 3
    elseif t2 > 0 then
        found = 2
    end
    if not phase or found > phase then
        aiBrain.OWPlusLandPhaseNow = found
        LOG('[OWPlus-FASE] ' .. tostring(aiBrain.Nickname) .. ': OK, fase di terra ' .. tostring(phase or 'iniziale') .. ' -> ' .. found .. ' (fabbriche finite di MAIN e angoli T1/T2/T3='
            .. t1 .. '/' .. t2 .. '/' .. t3 .. ', t=' .. math.floor(GetGameTimeSeconds()) .. 's)')
    end
    return aiBrain.OWPlusLandPhaseNow
end

-- Sess.115 (B34 passo 3), condizione dei builder T1 di 'OWPlus Main Land Production': il T1 di MAIN e' ancora ammesso? Solo log al cambio, nessun altro effetto.
function OWPlusMainT1Allowed(aiBrain)
    local phase = OWPlusLandPhase(aiBrain)
    local t1, t2, t3 = OWPlusLandTiers(aiBrain)
    local total = t1 + t2 + t3
    local allowed = phase < 3 and (total == 0 or (t2 + t3) / total < OWPlusT1FactoryShare)
    if allowed ~= aiBrain.OWPlusMainT1State then
        aiBrain.OWPlusMainT1State = allowed
        LOG('[OWPlus-FASE] ' .. tostring(aiBrain.Nickname) .. ': OK, produzione T1 di MAIN ' .. (allowed and 'accesa' or 'spenta') .. ' (fase ' .. phase
            .. ', fabbriche finite T1/T2/T3=' .. t1 .. '/' .. t2 .. '/' .. t3 .. ', t=' .. math.floor(GetGameTimeSeconds()) .. 's)')
    end
    return allowed
end

local function OWPlusCondLog(aiBrain, key, msg)
    aiBrain.OWPlusFactoryCondLogTime = aiBrain.OWPlusFactoryCondLogTime or {}
    local now = GetGameTimeSeconds()
    local last = aiBrain.OWPlusFactoryCondLogTime[key]
    if not last or now - last >= COND_LOG_INTERVAL_SECONDS then
        aiBrain.OWPlusFactoryCondLogTime[key] = now
        LOG(msg)
    end
end

-- Condizione: la base ha MENO fabbriche del suo obiettivo. layer = 'land' | 'air'.
-- Fallimento rumoroso: base senza obiettivo o assente dal censimento -> false con log.
function OWPlusFactoriesBelowTarget(aiBrain, locationKey, layer, label)
    if OWPlusMultiFactoryDisabled then
        return false
    end
    local target = OWPlusFactoryTarget(locationKey, layer)
    if not target then
        OWPlusCondLog(aiBrain, 'notarget_' .. tostring(locationKey) .. layer,
            '[OWPlus-FACTORY-COND] WARN: nessun obiettivo per "' .. tostring(locationKey) .. '" (' .. tostring(layer) .. ') -- builder "' .. tostring(label) .. '" = false')
        return false
    end
    local base = OWPlusFactoryCensus(aiBrain)[locationKey]
    if not base then
        OWPlusCondLog(aiBrain, 'nobase_' .. tostring(locationKey) .. layer,
            '[OWPlus-FACTORY-COND] "' .. tostring(locationKey) .. '" assente dal censimento (slot non registrato?) -- builder "' .. tostring(label) .. '" = false')
        return false
    end
    local result = base[layer] < target
    if result then
        OWPlusCondLog(aiBrain, 'ok_' .. tostring(locationKey) .. layer .. tostring(label),
            '[OWPlus-FACTORY-COND] OK: ' .. tostring(locationKey) .. ' ' .. layer .. ' fabbriche=' .. base[layer] .. ' < obiettivo ' .. target .. ' -- builder "' .. tostring(label) .. '" abilitato')
    end
    return result
end

-- Condizione: nessuna fabbrica del layer e' in costruzione in QUESTA base. Sostituisce il gate
-- nativo HaveLessThanUnitsInCategoryBeingBuilt, che e' GLOBALE: con fino a 3 fabbriche per
-- avamposto in costruzione, MAIN e gli angoli resterebbero bloccati dagli avamposti.
function OWPlusFactoriesNotBuilding(aiBrain, locationKey, layer, label)
    if OWPlusMultiFactoryDisabled then
        return false
    end
    local base = OWPlusFactoryCensus(aiBrain)[locationKey]
    if not base then
        return false
    end
    return base.building[layer] < 1
end

-- Condizione: la base ha ALMENO n fabbriche del layer indicato (es. angolo: terra costruita prima dell'aria).
function OWPlusFactoriesAtLeast(aiBrain, locationKey, n, layer, label)
    if OWPlusMultiFactoryDisabled then
        return false
    end
    local base = OWPlusFactoryCensus(aiBrain)[locationKey]
    if not base then
        OWPlusCondLog(aiBrain, 'nobase_' .. tostring(locationKey) .. layer,
            '[OWPlus-FACTORY-COND] "' .. tostring(locationKey) .. '" assente dal censimento -- builder "' .. tostring(label) .. '" = false')
        return false
    end
    return base[layer] >= n
end
