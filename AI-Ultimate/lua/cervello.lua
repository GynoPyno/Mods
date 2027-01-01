-- Il cervello di AI Ultimate. Parte dal brain di base di FAF, non da quello della sua IA.

local StandardBrain = import('/lua/aibrain.lua').AIBrain
local Opzioni = import('/mods/AI-Ultimate/lua/opzioni.lua')
local Bonus = import('/mods/AI-Ultimate/lua/bonus.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')
local Memoria = import('/mods/AI-Ultimate/lua/memoria.lua')
local Profilo = import('/mods/AI-Ultimate/lua/profilo.lua')
local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Economia = import('/mods/AI-Ultimate/lua/economia.lua')
local Base = import('/mods/AI-Ultimate/lua/base.lua')
local Cantieri = import('/mods/AI-Ultimate/lua/cantieri.lua')
local Produzione = import('/mods/AI-Ultimate/lua/produzione.lua')
local Sviluppo = import('/mods/AI-Ultimate/lua/sviluppo.lua')
local Recupero = import('/mods/AI-Ultimate/lua/recupero.lua')
local Difese = import('/mods/AI-Ultimate/lua/difese.lua')
local Potenziare = import('/mods/AI-Ultimate/lua/potenziare.lua')
local Stazioni = import('/mods/AI-Ultimate/lua/stazioni.lua')
local Comandante = import('/mods/AI-Ultimate/lua/comandante.lua')

AIBrain = Class(StandardBrain) {

    -- senza, FAF non considera la partita "con IA"
    SkirmishSystems = true,

    OnCreateAI = function(self, planName)
        StandardBrain.OnCreateAI(self, planName)
        Memoria.Crea(self)
        self.AIUltimate = true
        Profilo.Crea(self, Opzioni.Numero('AIUltimateBilancio'))
        Pressione.Crea(self)
        Bilancio.Crea(self)
        Economia.Crea(self)
        Base.Crea(self)
        Cantieri.Crea(self)
        Produzione.Crea(self)
        Sviluppo.Crea(self)
        Potenziare.Crea(self)
        Difese.Crea(self)
        Stazioni.Crea(self)
        Comandante.Crea(self)
        self.TettoUnita = Opzioni.Numero('AIUltimateUnita')
        Bonus.Imposta(self, Opzioni.Numero('AIUltimateRisorse'), Opzioni.Numero('AIUltimateCostruzione'))
        -- per ultimo: da qui in poi FAF dà i bonus alle unità create
        self.CheatEnabled = true
    end,

    OnIntelChange = function(self, segnale, tipo, valore)
        -- prima il brain di base: scatti di FAF e disturbatori
        StandardBrain.OnIntelChange(self, segnale, tipo, valore)
        if self.Memoria then Memoria.Avviso(self, segnale, tipo, valore) end
    end,

    OnUnitKilled = function(self, unita, uccisore, tipo, eccesso)
        StandardBrain.OnUnitKilled(self, unita, uccisore, tipo, eccesso)
        if self.Pressione then Pressione.Morta(self, unita) end
        if self.Economia then Economia.Morta(self, unita) end
        if self.Recupero then Recupero.Morta(self, unita) end
        if self.Base then Base.Morta(self, unita) end
    end,

    -- FAF la chiama per tutti i giocatori di seguito: un errore qui fermerebbe anche gli altri
    OnBeginSession = function(self)
        StandardBrain.OnBeginSession(self)
        -- adesso, nel caricamento: a partita avviata l'analisi bloccherebbe il gioco a tutti
        local riuscita, errore = pcall(self.AnalizzaMappa, self)
        if not riuscita then
            WARN(string.format('[AIU] a=%d mappa non analizzata: %s', self.Army, tostring(errore)))
        end
        self:ForkThread(self.Avvio)
    end,

    AnalizzaMappa = function(self)
        -- importati qui: navutils non va caricato prima che la partita sia pronta
        local Navigazione = import('/lua/sim/navutils.lua')
        local Mappa = import('/mods/AI-Ultimate/lua/mappa.lua')
        local Disegno = import('/mods/AI-Ultimate/lua/disegno.lua')
        local inizio = GetSystemTimeSecondsOnlyForProfileUse()
        Navigazione.Generate()
        self.Mappa = Mappa.Prepara()
        Diario.Scrivi(self, 'mappa', string.format('%s secondi=%.2f',
            self.Mappa.Riassunto, GetSystemTimeSecondsOnlyForProfileUse() - inizio))
        Disegno.Avvia(self, self.Mappa)
        local Territorio = import('/mods/AI-Ultimate/lua/territorio.lua')
        inizio = GetSystemTimeSecondsOnlyForProfileUse()
        self.Territorio = Territorio.Prepara(self)
        Diario.Scrivi(self, 'mappa', string.format('territorio %s secondi=%.2f',
            self.Territorio.Riassunto, GetSystemTimeSecondsOnlyForProfileUse() - inizio))
        import('/mods/AI-Ultimate/lua/vista.lua').Crea(self, self.Mappa)
        Memoria.Avvia(self)
        import('/mods/AI-Ultimate/lua/esploratori.lua').Avvia(self)
    end,

    Avvio = function(self)
        -- qui e non prima: AI-Uveso, se attiva, mette il suo tetto a tutte le IA durante la creazione
        SetArmyUnitCap(self.Army, self.TettoUnita)
        Diario.Scrivi(self, 'avvio', string.format('risorse=x%.1f costruzione=x%.1f unita_massime=%d',
            Opzioni.Numero('AIUltimateRisorse'), Opzioni.Numero('AIUltimateCostruzione'), GetArmyUnitCap(self.Army)))
        Diario.Avvia(self, 30)
        Pressione.Avvia(self)
        Bilancio.Avvia(self)
        -- spegne e riaccende i fabbricatori secondo l'energia: FAF la avvia solo per i giocatori umani
        self.EnergyExcessThread = ForkThread(self.ToggleEnergyExcessUnitsThread, self)
        Diario.Scrivi(self, 'bilancio', string.format('economia=%d militare=%d a_sorte=%s',
            self.Profilo.Economia, 100 - self.Profilo.Economia, self.Profilo.Sorteggiata and 'si' or 'no'))
        -- l'analisi della mappa può fallire
        if self.Territorio then
            Base.Avvia(self)
            Profilo.Sorteggia(self)
        end
        if self.Territorio then Economia.Avvia(self) end
        -- nelle misure e nella scena della base gli ingegneri li comanda la prova
        local sonda = ScenarioInfo.Options.AIUltimateSonda
        if self.Territorio and sonda ~= 'si' and sonda ~= 'base' then
            Cantieri.Avvia(self)
            -- dopo: conta sulle mani che cantieri ha già raccolto
            Produzione.Avvia(self)
            -- dopo: legge la massa per zona che produzione ha già contato
            Sviluppo.Avvia(self)
            Difese.Avvia(self)
            Stazioni.Avvia(self)
            Potenziare.Avvia(self)
            Comandante.Avvia(self)
        end
        if ScenarioInfo.Options.AIUltimateSonda == 'si' then
            import('/mods/AI-Ultimate/lua/sonda.lua').Avvia(self)
        elseif ScenarioInfo.Options.AIUltimateSonda == 'economia' then
            import('/mods/AI-Ultimate/lua/sonda.lua').AvviaEconomia(self)
        elseif ScenarioInfo.Options.AIUltimateSonda == 'base' then
            import('/mods/AI-Ultimate/lua/scena_base.lua').Avvia(self)
        elseif ScenarioInfo.Options.AIUltimateSonda == 'attacco' then
            import('/mods/AI-Ultimate/lua/scena_attacco.lua').Avvia(self)
        end
    end,
}
