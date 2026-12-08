# VepIndustries Market

Aide un artisan à savoir si les objets qu'il fabrique se vendent à l'hôtel des ventes, en complément des outils de calcul de profit. Pensé pour un joueur seul d'abord, pour une guilde ensuite.

`_Avoid_` liste les mots à écarter du texte (tickets, specs, messages). Dans le code, en anglais, le concept porte le nom donné par `_Code_`.

## Données

**Scan complet**:
Relevé de toutes les enchères de l'hôtel des ventes à un instant donné, limité à un toutes les 15 minutes par le serveur.
_Avoid_: Full scan, getAll, replicate (sauf pour nommer l'API du jeu `C_AuctionHouse.ReplicateItems` ou le mode replicate d'Auctionator)
_Code_: `fullScan`

**Historique**:
Pour un objet, par jour : le prix minimum vu et le stock maximum vu, tel que l'enregistre Auctionator.
_Avoid_: Price history, base de prix
_Code_: `history`

**Stock**:
Nombre total d'unités d'un objet en vente à un instant donné, toutes enchères confondues.
_Avoid_: Disponible, available, quantité
_Code_: `stock`

**Prix minimum**:
Prix unitaire d'achat immédiat le plus bas pour un objet à un instant donné.
_Avoid_: Prix, buyout
_Code_: `price`

**Palier**:
Dans un scan complet, l'ensemble des enchères d'un objet au même prix unitaire et à la même taille de lot. Les enchères n'ayant pas d'identifiant, c'est la plus petite unité qu'on peut suivre d'un scan à l'autre.
_Avoid_: Enchère, ligne, tier
_Code_: `tier`

**Résumé journalier**:
Pour un objet, par jour Auctionator : le prix minimum et le stock maximum vus dans les scans complets du jour, le nombre de ces scans et les ventes estimées des Comparaisons fusionnées par Tranche, avec la durée sur laquelle elles portent. Conservé 21 jours.
_Avoid_: Daily, agrégat
_Code_: `daily`

**Comparaison**:
Résultat de la comparaison de deux scans complets consécutifs d'un même joueur : hôtel des ventes (royaume, faction), auteur (le compte du joueur, sous le nom de son premier personnage à avoir scanné), heure de début et de fin, et par objet les unités vendues (ventes estimées), le stock et le prix minimum du second scan. Identifiée par son auteur et son heure de début. C'est ce qui circule entre joueurs et vers le VPS.
_Avoid_: Diff, delta, paire de scans
_Code_: `comparison` (`start`, `finish`, `items`)

**Tranche**:
Demi-heure fixe du jour Auctionator (00:00-00:30, ...), unité de fusion des Comparaisons : chaque Comparaison répartit ses ventes au prorata du temps passé dans chaque Tranche ; sur une même Tranche, les Comparaisons d'un même auteur s'additionnent et celles de plusieurs auteurs donnent leur moyenne, pour ne pas compter deux fois les mêmes achats. Règle et cas communs à l'addon et au serveur : `tests/merge-cases.json`.
_Avoid_: Créneau, slot, bucket
_Code_: `tranche` (`TRANCHE`, `Market.Merge`)

**Script de synchro**:
Script PowerShell livré avec l'addon qui fait le lien entre la sauvegarde du jeu et le VPS : installé une fois par `installer.cmd` avec le code d'invitation de l'ami, il tourne en tâche planifiée toutes les 15 minutes de la session Windows ; quand le jeu a écrit une nouvelle sauvegarde, il envoie les nouvelles Comparaisons au VPS et écrit le fichier de données de l'addon. Il se retire si l'addon disparaît ou après 30 jours sans nouvelle sauvegarde.
_Avoid_: Client, companion, passerelle, synchro (seul, pour le script)
_Code_: `Sync.ps1`; le code d'invitation est le `Sync-Code` de l'API

## Analyse

**Tendance**:
Évolution relative du prix minimum et du stock d'un objet entre le dernier jour de l'historique et la médiane des jours précédents de la fenêtre.
_Avoid_: Trend, évolution
_Code_: `trend`

**Ventes estimées**:
Nombre d'unités d'un objet probablement achetées entre deux scans complets, déduit des enchères disparues avant leur expiration, en supposant que les acheteurs prennent les moins chères : on compte les unités disparues par prix unitaire, jusqu'au nouveau prix minimum.

Si le prix minimum baisse, on considère aussi les disparitions à l'ancien minimum, après déduction de toutes les quantités apparues à d'autres prix (moins **ou** plus chers), qui pourraient être des remises en vente. On ne retient ce calcul que s'il dépasse le calcul habituel, sans additionner les deux. Les disparitions au-dessus des deux minimums restent ignorées. Exemple : 10 unités à 100 deviennent 4 à 100 et 2 à 90 → 4 ventes estimées, et non 0 ; 10 unités simplement déplacées à 90 → 0.

Cela reste une estimation : sans identifiant d'enchère, un retrait au prix le plus bas peut ressembler à un achat. Des apports indépendants peuvent aussi masquer de vraies ventes. La règle s'applique aux nouvelles Comparaisons ; les anciennes ne sont pas recalculables sans leurs deux scans complets.
_Avoid_: Sale rate, ventes, demande
_Code_: `estimatedSales` (`estimatedSalesPerDay` ramené à un jour)

**Valeur vendue par jour**:
Or qui passe chaque jour sur un objet, tous vendeurs confondus : ventes estimées par jour × prix minimum actuel. Un seul chiffre comparable d'un objet à l'autre, pour savoir où va l'argent (un objet cher peu vendu peut peser moins qu'un objet bon marché très vendu).
_Avoid_: Chiffre d'affaires, volume, CA
_Code_: `goldPerDay` (cuivre)

**Fiable**:
Se dit des ventes estimées d'un objet quand au moins deux jours de la fenêtre ont une comparaison de scans complets (donc au moins trois scans) et qu'elles portent sur au moins une heure, et d'un jour quand il est dans la fenêtre d'un objet fiable. Non fiables, elles sont grisées et le verdict se fonde sur la tendance ; sous une heure comparée (sur la fenêtre, ou sur un jour), l'addon affiche « pas assez de scans » au lieu d'un nombre.
_Avoid_: Sûr, confiance (sauf dans le code)
_Code_: `confidence = "high"` pour l'objet, `reliable` pour un jour du résumé journalier

**Verdict**:
Classement d'un objet en Demande, Stable ou Saturé. Il se fonde sur les ventes estimées quand elles sont fiables, sinon sur les ventes par jour de la région selon TSM, sinon sur les ventes estimées de Goonberg Terminal (le stock du Prix du moment, s'il a moins de 24 h, face à elles, mêmes seuils), sinon sur la tendance ; l'infobulle indique laquelle.
_Avoid_: Statut, note, score
_Code_: `verdict` (`"demand"`, `"stable"`, `"saturated"`, `"none"` faute de données), sa source `source` (`"sales"`, `"tsm"`, `"goonberg"`, `"trend"`), `salesPerDay`

**Demande**:
Verdict d'un objet qui s'écoule : au rythme des ventes estimées, le stock actuel part en moins de quelques jours ; sans ventes estimées fiables, stock qui baisse sans que le prix chute.
_Avoid_: Hot, populaire
_Code_: `demand` (seuil `DEMAND_DAYS`)

**Saturé**:
Verdict d'un objet dont l'offre dépasse ce que les acheteurs absorbent : au rythme des ventes estimées, le stock actuel tient plus d'une semaine environ, ou rien ne se vend ; sans ventes estimées fiables, le stock s'accumule ou le prix baisse.
_Avoid_: Mort, invendable
_Code_: `saturated` (seuil `SATURATED_DAYS`)

**Fenêtre**:
Nombre de jours d'historique pris en compte pour la tendance (7 par défaut).
_Avoid_: Période, range
_Code_: `WINDOW`

## Alertes

**Alerte**:
Condition nommée par le joueur, vérifiée après chacun de ses Scans complets et après chaque Comparaison reçue d'un ami et gardée : l'addon le prévient (message dans le chat, bandeau à l'écran, son) quand elle devient vraie, une seule fois, puis se réarme quand elle est de nouveau évaluée fausse. Une Condition qui ne peut pas être évaluée (données trop vieilles ou insuffisantes, objet pas en vente) ne déclenche ni ne réarme. Communes à tous les personnages du compte.
_Avoid_: Notification, alarme, trigger
_Code_: `alert` (`src/Alerts.lua`, `VepIndustriesMarketDB.alerts`, `fired`)

**Condition**:
Texte qui compare des valeurs d'objets entre elles ou à des nombres et montants en or écrits comme en jeu (`7g50`, `70s`, `1g20s5c`, ou `po`/`pa`/`pc`) : `prix` (Prix minimum) et `stock` (Stock) lus sur le Dernier relevé, `ventes` (Ventes estimées par jour), `verdict` (Verdict, avec `=` seulement), `tendance` (Tendance du prix en %) et `valeur` (Valeur vendue par jour) lus sur le rapport de l'objet, et de TSM `prixRegion` (prix de vente moyen de la région), `ventesRegion` (ventes par jour de la région), `tauxVente` (taux de vente de la région, en %) et `prixMarche` (valeur de marché du royaume). Formules avec `+ - * /` (et `× ÷`), comparaisons `< > <= >= =` (et `≤ ≥`), reliées par `ET` / `OU` (ET d'abord) et des parenthèses. Une Condition qui lit des Ventes estimées, un Verdict ou une Valeur vendue par jour non Fiables n'est pas évaluée (« données insuffisantes »). L'objet est désigné par un shift-clic (lien) ou par son nom anglais exact entre crochets, gardé sous forme d'itemID (`[7080].prix > 7g50`).
_Avoid_: Règle, filtre, critère
_Code_: `condition` (`Alerts.Parse`, `Alerts.Evaluate`)

**Dernier relevé** (ou **Prix du moment**):
Pour un objet, le prix minimum et le stock du relevé le plus récent à heure exacte, toutes Sources confondues : le Scan complet stocké, les Comparaisons gardées de la faction du joueur (son prix minimum et son stock à la fin de la Comparaison), le dernier passage de Goonberg Terminal (le sien ou celui d'un membre de guilde) ; un relevé qui ne liste pas l'objet dit qu'il n'est pas en vente. S'il a plus de 24 h, la journée Auctionator du jour prend le relais, puis le prix minimum (ou la valeur de marché) de TSM, sans date ni stock. Trop vieux au-delà de 24 h : une Alerte qui en dépend ne se déclenche pas (« données trop vieilles »). Il porte sa Source et son âge, affichés à côté du prix.
_Avoid_: Dernier scan, dernier prix, cours
_Code_: `Market.LastReading` (`source`, `time`, `detail`), `Report.reading`

**Source**:
D'où vient une valeur : un Scan complet du joueur ou une Comparaison d'un ami (relevés VIM), l'historique d'Auctionator, TSM (TradeSkillMaster, par son API publique : valeurs de son appli, sans date de téléchargement ; les valeurs « région » couvrent tout Forever-EU), la sauvegarde de Goonberg Terminal (ses scans, ceux de la guilde, ses ventes estimées). Lue sans jamais être écrite ; seuls les relevés VIM entrent dans les Comparaisons, l'échange en jeu et le Script de synchro. `/vim status` dit pour chacune si elle est présente, absente ou d'un format non reconnu.
_Avoid_: Fournisseur, provider, origine
_Code_: `GM.Sources` (`src/Sources.lua`, `Sources.Label`, `Sources.Status`)

**Type d'Alerte**:
Forme sous laquelle le joueur décrit une Alerte : **Seuil** (une valeur d'un objet au-dessus, en dessous ou égale à un montant, lignes reliées par ET / OU), **Crafter ou vendre** (un objet fabriqué et ses ingrédients avec leur quantité, prix fixe facultatif par ingrédient) ou **Formule libre** (une Condition écrite à la main). Seuil et Crafter ou vendre s'écrivent en Condition et s'évaluent comme elle.
_Avoid_: Mode, catégorie
_Code_: `type` (`"threshold"`, `"craft"`, `"formula"`)

**Crafter ou vendre**:
Alerte qui compare le prix d'un objet fabriqué après la taxe de l'hôtel des ventes (× 0,95) à la somme de ses ingrédients (quantité × prix fixe, sinon Prix minimum du Dernier relevé) : « crafter » si la marge est positive, « vendre les ingrédients » sinon. Elle prévient au premier calcul puis à chaque changement de meilleure option ; données trop vieilles ou objet pas en vente ne changent rien.
_Avoid_: Recette rentable, profit
_Code_: `craft` (états `"craft"` / `"sell"`, `last` : le dernier annoncé)

**Explication**:
Phrase française générée pour une Alerte à partir de son type et des valeurs du moment (ex. « Crafte la Robe of Winter Night : elle rapporte 4 po 10 pa de plus que ses ingrédients. »), affichée dans `/vim alertes`, l'onglet Alertes et le bandeau, suivie de la note perso du joueur s'il en a écrit une.
_Avoid_: Description, résumé
_Code_: `Alerts.Explain` (`note`)

**Modèle**:
Alerte enregistrée pour être réutilisée : ses objets deviennent des emplacements (le même objet, un seul emplacement), le reste (type, valeurs, sens, montants, quantités, prix fixes, formule, note) est gardé. « Nouvelle Alerte depuis un Modèle » demande un objet par emplacement. Communs à tous les personnages du compte.
_Avoid_: Gabarit, template, preset
_Code_: `VepIndustriesMarketDB.alertModels` (`Alerts.SaveModel`, `Alerts.FromModel`, `slots`)
