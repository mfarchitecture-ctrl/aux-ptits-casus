-- Le vrai loot.
-- 1. Le maître du butin ouvre le corps d'un boss : le loot en cours se crée avec les objets du seuil.
-- 2. Il annonce un objet : avertissement de raid + canal raid, et message d'addon « LO » pour les autres addons.
-- 3. Chaque addon du raid lit dans le chat les +0, +1, +1 DL, +2 (ou « passe ») et les /rand,
--    puis applique les règles de la guilde pour proposer le gagnant.
-- 4. Le maître du butin attribue : l'objet est donné si le corps est ouvert, et « LW » part aux autres addons,
--    qui l'ajoutent tous à leur historique. « LP » : objet clos sans preneur. « LR » : /rand à refaire.
-- Les données ont le même format que la démo (/pc test) : les pages Loot, Fenêtres et Historique les affichent.
local _, ns = ...
local Api = ns.Api
local Loot = {}
ns.Loot = Loot

local ORDRE = { "+0", "+1", "+1 DL", "+2" }
local ANNONCE = " : +1, +1 DL ou +2" -- fin du message d'annonce d'un objet dans le chat
local CHOIX = { ["+0"] = "+0", ["+1"] = "+1", ["+1 dl"] = "+1 DL", ["+1dl"] = "+1 DL", ["+2"] = "+2", ["passe"] = "passe",
  ["pass"] = "passe" }
-- "%s obtient un %d (%d-%d)." -> motif qui lit le nom, le score, le minimum et le maximum.
local MOTIF_RAND = "^" .. RANDOM_ROLL_RESULT:gsub("[%(%)%.%-%+%[%]]", "%%%0"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)") .. "$"

local actuel -- loot en cours, nil si aucun
local dernierBoss -- nom du dernier boss tué

function Loot.Actuel()
  return actuel
end

local function Canal()
  return IsInRaid() and "RAID" or "PARTY"
end

local function Envoyer(texte)
  C_ChatInfo.SendAddonMessage("PtitsCasus", texte, Canal())
end

local function Maj()
  if actuel then
    actuel.version = (actuel.version or 0) + 1
  end
  ns.UI.MajLoot()
end

local function EnCours()
  for i, objet in ipairs(actuel and actuel.file or {}) do
    if objet.enCours then
      return objet, i
    end
  end
end

local function Termine()
  for _, objet in ipairs(actuel.file) do
    if not objet.fini then
      return false
    end
  end
  return true
end

------------------------------------------------------------------------
-- Historique : PtitsCasusDB.historique, une soirée par jour, la plus récente en premier.
-- { cle = "2026-12-13", titre, presents = { [nom] = true }, lignes = { { boss, objet, qualite, nom, palier, rand } } }
-- Palier « PU » quand le gagnant est hors guilde (comme dans la démo et les statistiques).
------------------------------------------------------------------------
function Loot.Historique()
  PtitsCasusDB.historique = PtitsCasusDB.historique or {}
  local aujourdhui = date("%Y-%m-%d")
  for _, s in ipairs(PtitsCasusDB.historique) do
    s.enCours = s.cle == aujourdhui
  end
  return PtitsCasusDB.historique
end

-- Soirée du jour (créée si « creer »), nil sinon.
local function Soiree(creer)
  local historique = Loot.Historique()
  if historique[1] and historique[1].enCours then
    return historique[1]
  end
  if creer then
    local s = { cle = date("%Y-%m-%d"), titre = date("%d/%m/%Y") .. " · " .. (actuel and actuel.instance or ""),
      presents = {}, lignes = {}, enCours = true }
    table.insert(historique, 1, s)
    return s
  end
end

-- Objets gagnés ce soir : { { objet, qualite, nom, palier, ... } }
function Loot.LignesDuJour()
  local s = Soiree(false)
  return s and s.lignes or {}
end

-- Aide au +0 : soirées où le joueur était là sans rien gagner, depuis son dernier objet.
function Loot.SansLoot()
  local compte, arrete = {}, {}
  for _, s in ipairs(Loot.Historique()) do
    local gagnants = {}
    for _, l in ipairs(s.lignes) do
      gagnants[l.nom] = true
    end
    for nom in pairs(s.presents) do
      compte[nom] = compte[nom] or 0
      if gagnants[nom] then
        arrete[nom] = true
      elseif not arrete[nom] then
        compte[nom] = compte[nom] + 1
      end
    end
  end
  local liste = {}
  for nom, n in pairs(compte) do
    if Api.EstMembre(nom) then
      table.insert(liste, { nom = nom, soirees = n })
    end
  end
  table.sort(liste, function(a, b)
    return a.soirees > b.soirees or (a.soirees == b.soirees and a.nom < b.nom)
  end)
  for i = #liste, 19, -1 do
    liste[i] = nil -- la carte n'a de place que pour 18 joueurs
  end
  return liste
end

------------------------------------------------------------------------
-- Règles de la guilde : qui gagne l'objet, d'après les annonces et les /rand.
------------------------------------------------------------------------
local function Calculer(objet)
  local UI = ns.UI
  local dejaLoote = {}
  for _, l in ipairs(Loot.LignesDuJour()) do
    dejaLoote[l.nom] = true
  end
  local puPresent = false
  for nom in pairs(objet.choix) do
    puPresent = puPresent or not Api.EstMembre(nom)
  end

  local parPalier = {}
  for nom, choix in pairs(objet.choix) do
    local palier, note = choix, nil
    if choix == "+0" then
      palier = "+1" -- sans +0 valable, il compte comme un +1
    end
    if UI.AZero(nom) and choix ~= "+2" then
      if puPresent then
        note = "+0 annulé : PU présent"
      else
        palier = "+0"
      end
    elseif choix == "+0" then
      note = "+0 non coché"
    end
    if palier == "+1" and dejaLoote[nom] and UI.Reglage("corrigerDL", true) then
      palier, note = "+1 DL", "déjà looté ce soir"
    end
    parPalier[palier] = parPalier[palier] or {}
    table.insert(parPalier[palier], { nom = nom, pu = not Api.EstMembre(nom), note = note, alerte = note ~= nil,
      rand = objet.rands[nom] })
  end

  objet.paliers, objet.gagnant, objet.palierGagnant, objet.raison = {}, nil, nil, nil
  for _, p in ipairs(ORDRE) do
    local lignes = parPalier[p]
    if lignes then
      table.sort(lignes, function(a, b)
        return (a.rand or 0) > (b.rand or 0) or ((a.rand or 0) == (b.rand or 0) and a.nom < b.nom)
      end)
      table.insert(objet.paliers, { palier = p, sous = #lignes .. " annonce(s)", lignes = lignes })
      if not objet.raison then -- premier palier avec des annonces : le gagnant est là
        objet.palierGagnant = p
        local manquants = {}
        for _, l in ipairs(lignes) do
          if not l.rand then
            table.insert(manquants, l.nom)
          end
        end
        if #lignes == 1 then
          objet.gagnant, objet.raison = lignes[1].nom, "Seul en " .. p .. "."
        elseif #manquants > 0 then
          objet.raison = "Égalité en " .. p .. " : /rand attendu de " .. table.concat(manquants, ", ") .. "."
        elseif lignes[1].rand == lignes[2].rand then
          objet.raison = "Égalité au /rand : relance les /rand."
        else
          objet.gagnant = lignes[1].nom
          objet.raison = "Meilleur /rand en " .. p .. " (" .. lignes[1].rand .. ")."
        end
      end
    end
  end
  objet.raison = objet.raison or "Aucune annonce pour l'instant."
  for _, p in ipairs(objet.paliers) do
    for _, l in ipairs(p.lignes) do
      l.gagnant = l.nom == objet.gagnant
    end
  end
  -- Annonces au format des petites fenêtres : { { palier, qui = { { nom, rand } }, gagnant } }
  objet.annonces = {}
  for _, p in ipairs(objet.paliers) do
    local a = { palier = p.palier, qui = {} }
    for _, l in ipairs(p.lignes) do
      table.insert(a.qui, { l.nom, l.rand })
      if l.gagnant then
        a.gagnant = l.nom
      end
    end
    table.insert(objet.annonces, a)
  end
  if objet.enCours then
    actuel.paliers, actuel.raison, actuel.gagnant = objet.paliers, objet.raison, objet.gagnant or "..."
  end
end

------------------------------------------------------------------------
-- Création du loot et des objets.
------------------------------------------------------------------------
local function NouveauLoot()
  actuel = { boss = dernierBoss or "Butin", instance = Api.NomInstance(), file = {}, chat = {}, paliers = {},
    gagnant = "...", raison = "" }
end

local function NouvelObjet(lien)
  local qualite, emplacement = Api.InfosObjet(lien)
  local objet = { lien = lien, nom = lien:match("%[(.-)%]") or lien, qualite = qualite, emplacement = emplacement,
    utilisable = true, choix = {}, rands = {}, chat = {} }
  objet.etat, objet.etatJoueur, objet.etatMini = "En attente", "En attente", "En attente"
  table.insert(actuel.file, objet)
  Calculer(objet)
  return objet
end

local function Etat(objet, texte)
  objet.etat, objet.etatJoueur, objet.etatMini = texte, texte, texte
end

-- Corps ouvert par le maître du butin : nouveau loot, sauf si le précédent n'est pas fini
-- (corps rouvert pour donner un objet).
local function CorpsOuvert()
  if not Api.SuisMaitreButin() or (actuel and not Termine()) then
    return
  end
  local objets = {}
  for _, o in ipairs(Api.LireButin()) do
    if o.qualite >= Api.SeuilButin() then
      table.insert(objets, o.lien)
    end
  end
  if #objets == 0 then
    return
  end
  NouveauLoot()
  for _, lien in ipairs(objets) do
    NouvelObjet(lien)
  end
  ns.UI.OuvrirLootAuto()
  Maj()
end

------------------------------------------------------------------------
-- Messages reçus (addon et chat), les mêmes pour tout le raid.
------------------------------------------------------------------------
-- Objet ouvert aux annonces.
local function Ouvert(lien)
  if not actuel or Termine() then
    NouveauLoot()
  end
  local objet
  for _, o in ipairs(actuel.file) do
    if o.lien == lien and not o.fini then
      objet = o
      break
    end
  end
  objet = objet or NouvelObjet(lien)
  local avant = EnCours()
  if avant and avant ~= objet then
    avant.enCours = nil
    Etat(avant, "En attente")
  end
  objet.enCours = true
  Etat(objet, "Annonces ouvertes")
  actuel.chat = objet.chat
  Calculer(objet)
  if ns.UI.Reglage("son", false) then
    PlaySound(SOUNDKIT.RAID_WARNING)
  end
  ns.UI.OuvrirLootAuto()
  Maj()
end

-- Objet terminé, gagné par « nom » ou sans preneur (nom nil).
local function Fini(lien, nom, palier, rand)
  local objet
  for _, o in ipairs(actuel and actuel.file or {}) do
    if o.lien == lien and not o.fini and (not objet or o.enCours) then
      objet = o
    end
  end
  if objet then
    objet.fini, objet.enCours = true, nil
    Etat(objet, nom and ("» " .. nom .. " (" .. palier .. ")") or "Sans preneur")
    Calculer(objet)
  end
  if nom then
    local s = Soiree(true)
    local qualite = Api.InfosObjet(lien)
    table.insert(s.lignes, { boss = actuel and actuel.boss or "", objet = lien:match("%[(.-)%]") or lien,
      qualite = qualite, nom = nom, palier = Api.EstMembre(nom) and palier or "PU", rand = rand or "" })
    for _, present in ipairs(Api.MembresGroupe()) do
      s.presents[present] = true
    end
    -- Le +0 ne vaut que pour un loot.
    if ns.UI.AZero(nom) and (palier == "+0" or ns.UI.Reglage("zeroPerduPU", true)) then
      ns.UI.MettreZero(nom, false)
    end
  end
  Maj()
end

local function MessageAddon(texte, canal)
  if canal ~= "RAID" and canal ~= "PARTY" then
    return
  end
  local sorte, reste = texte:sub(1, 2), texte:sub(3)
  if sorte == "LO" then
    Ouvert(reste)
  elseif sorte == "LW" then
    local palier, rand, nom, lien = reste:match("^([^~]+)~([^~]*)~([^~]+)~(.+)$")
    if lien then
      Fini(lien, nom, palier, rand ~= "" and rand or nil)
    end
  elseif sorte == "LP" then
    Fini(reste)
  elseif sorte == "LR" then
    local objet = EnCours()
    if objet then
      objet.rands = {}
      Calculer(objet)
      Maj()
    end
  end
end

-- Garde les derniers messages du chat pendant les annonces d'un objet.
local function Noter(objet, ligne)
  ligne.heure = date("%H:%M")
  table.insert(objet.chat, ligne)
  if #objet.chat > 40 then
    table.remove(objet.chat, 1)
  end
end

local function MessageChat(texte, auteur)
  local objet = EnCours()
  if not objet then
    return
  end
  local nom = Api.NomCourt(auteur)
  Noter(objet, { qui = nom, texte = texte })
  local choix = CHOIX[strtrim(texte):lower()]
  if choix == "passe" then
    objet.choix[nom] = nil
  elseif choix then
    objet.choix[nom] = choix
  end
  Calculer(objet)
  Maj()
end

-- /rand : seul le premier /rand 1-100 de chaque joueur qui a annoncé compte.
local function MessageSysteme(texte)
  local objet = EnCours()
  local qui, score, bas, haut = texte:match(MOTIF_RAND)
  if not objet or not qui then
    return
  end
  Noter(objet, { texte = texte, style = "systeme" })
  local nom = Api.NomDansGroupe(qui)
  if bas == "1" and haut == "100" and objet.choix[nom] and not objet.rands[nom] then
    objet.rands[nom] = tonumber(score)
  end
  Calculer(objet)
  Maj()
end

------------------------------------------------------------------------
-- Boutons du maître du butin.
------------------------------------------------------------------------
function Loot.Annoncer(i)
  local objet = actuel.file[i]
  local texte = objet.lien .. ANNONCE
  if ns.UI.Reglage("avertissement", true) and IsInRaid()
    and (UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")) then
    SendChatMessage(texte, "RAID_WARNING")
  end
  SendChatMessage(texte, Canal())
  Envoyer("LO" .. objet.lien)
end

-- Annonce le premier objet pas encore annoncé.
function Loot.Prochain()
  for i, objet in ipairs(actuel and actuel.file or {}) do
    if not objet.fini and not objet.enCours then
      return i
    end
  end
end

function Loot.Suivant()
  local i = Loot.Prochain()
  if i then
    Loot.Annoncer(i)
  end
end

function Loot.Attribuer()
  local objet = EnCours()
  if not objet then
    return
  end
  if not objet.gagnant then
    print("Aux Ptits Casus : pas encore de gagnant. " .. objet.raison)
    return
  end
  local rand = objet.rands[objet.gagnant]
  Api.Donner(objet.lien, objet.gagnant)
  if ns.UI.Reglage("annoncerGagnant", true) then
    SendChatMessage("[APC] " .. objet.gagnant .. " remporte " .. objet.lien .. " en " .. objet.palierGagnant
      .. (rand and (" (/rand " .. rand .. ")") or ""), Canal())
  end
  Envoyer(table.concat({ "LW" .. objet.palierGagnant, rand or "", objet.gagnant, objet.lien }, "~"))
end

function Loot.Clore()
  local objet = EnCours()
  if objet then
    Envoyer("LP" .. objet.lien)
  end
end

-- Égalité : on efface les /rand et on demande aux joueurs du palier de relancer.
function Loot.Relancer()
  local objet = EnCours()
  if not objet or not objet.palierGagnant then
    return
  end
  local noms = {}
  for _, p in ipairs(objet.paliers) do
    if p.palier == objet.palierGagnant then
      for _, l in ipairs(p.lignes) do
        table.insert(noms, l.nom)
      end
    end
  end
  SendChatMessage("[APC] " .. objet.lien .. " : /rand pour " .. table.concat(noms, ", "), Canal())
  Envoyer("LR")
end

local frame = CreateFrame("Frame")
for _, event in ipairs({ "ENCOUNTER_END", "LOOT_OPENED", "CHAT_MSG_ADDON", "CHAT_MSG_SYSTEM", "CHAT_MSG_RAID",
  "CHAT_MSG_RAID_LEADER", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER" }) do
  frame:RegisterEvent(event)
end
frame:SetScript("OnEvent", function(_, event, ...)
  if not PtitsCasusDB then
    return
  end
  if event == "ENCOUNTER_END" then
    local _, nom, _, _, reussi = ...
    if reussi == 1 then
      dernierBoss = nom
    end
  elseif event == "LOOT_OPENED" then
    CorpsOuvert()
  elseif event == "CHAT_MSG_ADDON" then
    local prefixe, texte, canal = ...
    if Api.EstNotrePrefixe(prefixe) then
      MessageAddon(texte, canal)
    end
  elseif event == "CHAT_MSG_SYSTEM" then
    MessageSysteme(...)
  else
    local texte, auteur = ...
    MessageChat(texte, auteur)
  end
end)
