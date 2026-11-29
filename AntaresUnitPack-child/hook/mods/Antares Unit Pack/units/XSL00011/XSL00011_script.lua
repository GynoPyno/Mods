-- Fix B26 (sess.106): XSL00011 (Seraphim Experimental ACU) estende SWalkingLandUnit, ma i suoi gestori
-- (OnPrepareArmToBuild, OnStopBuild, OnStopCapture, OnFailedCapture, OnStopReclaim, OnFailedToBuild) usano
-- self.BuildArmManipulator, che FAF crea SOLO in ConstructionUnit.OnCreate (SetupBuildBones, defaultunits.lua):
-- un WalkingLandUnit non lo ha mai, quindi ogni ordine di costruzione/cattura/recupero falliva con
-- "attempt to call method `SetPrecedence' (a nil value)" (8.444 volte nel log del 28/11, tutte di questa unita').
-- Il blueprint definisce gia' General.BuildBones (YawBone/PitchBone/AimBone = 'AttachPoint') e SetupBuildBones e'
-- un metodo della classe base Unit: basta chiamarlo alla creazione. Nessun'altra riga dello script originale cambia.
-- Rollback: OWPlusXsl00011BuildArmFixDisabled = true (torna lo script originale, con i suoi errori).
local OWPlusXsl00011BuildArmFixDisabled = false

local OWPlusXsl00011SWalkingLandUnit = import('/lua/seraphimunits.lua').SWalkingLandUnit

if OWPlusXsl00011BuildArmFixDisabled then
    LOG('[AntaresUnitPack-child] XSL00011_script: OWPlusXsl00011BuildArmFixDisabled=true, script originale (BuildArmManipulator assente)')
else
    LOG('[AntaresUnitPack-child] XSL00011_script: OK, aggancio OnCreate che crea il BuildArmManipulator (B26)')
    XSL00011.OnCreate = function(self)
        OWPlusXsl00011SWalkingLandUnit.OnCreate(self)
        if not self.BuildArmManipulator then
            self:SetupBuildBones()
            LOG('[AntaresUnitPack-child] XSL00011.OnCreate: OK, BuildArmManipulator creato (' .. tostring(self.BuildArmManipulator ~= nil) .. ')')
        end
    end
end
