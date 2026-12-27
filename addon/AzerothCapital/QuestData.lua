-- Azeroth Capital - the goods sold at auction that the game's quests ask
-- for. Written by scripts/gen-quest-goods.py: do not edit by hand.
--
-- Data from Efficient Games (https://efficient.games), licensed under CC BY
-- 4.0 (https://creativecommons.org/licenses/by/4.0/), selected and merged.
-- Game content belongs to Blizzard Entertainment.
--
-- One quest a line: the numbers of the quest (one for each side, city or
-- class where the game has several alike) : the level it asks : the side
-- (A, H, or - for both) : who it is for (a class, a profession, "season",
-- "darkmoon", or -) : what its chain leads to ("tier05", "mount", "city",
-- "enchant", or -) : item=units, ... : its English title.

local _, ns = ...


ns.QuestData = {
	build = "1.60.1.71619",
	quests = [[
95821:1:-:-:-:3821=5,3860=12,4234=30:A Quick Craft
95818:1:-:-:-:3821=5,3860=25,4234=15:A Quick Craft
91736:1:-:-:-:4536=4:Applejack Still
3861:1:A:-:-:11109=1:CLUCK!
7881:1:-:darkmoon:-:2309=3:Carnival Boots
7889:1:-:darkmoon:-:3240=10:Coarse Weightstone
7894:1:-:darkmoon:-:4363=5:Copper Modulator
7907:1:-:darkmoon:-:19228=1:Darkmoon Beast Deck
7929:1:-:darkmoon:-:19267=1:Darkmoon Elementals Deck
7927:1:-:darkmoon:-:19277=1:Darkmoon Portals Deck
7928:1:-:darkmoon:-:19257=1:Darkmoon Warlords Deck
308:1:-:-:-:2686=1:Distracting Jarven
92811,92812:1:-:-:-:254432=5:Economic Warfare
1618:1:-:blacksmithing:-:2857=4,6214=4:Gearing Redridge
16:1:-:-:-:159=1:Give Gerard a Drink
4161:1:-:cooking:-:5465=7:Recipe of the Kaldorei
80001:1:-:-:-:4470=1,4471=1:Rekindle
4295:1:-:-:-:11325=2:Rocknot's Ale
7899:1:-:darkmoon:-:5134=5:Small Furry Paws
1578:1:-:blacksmithing:-:2845=6,2851=6:Supplying the Front
117:1:-:-:-:1274=5:Thunderbrew
317:2:-:-:-:769=4:Stocking Jetsteam
1581:4:-:alchemy:-:2454=6,5997=2:Elixirs for the Bladeleafs
768:4:-:-:-:2318=12:Gathering Leather
769:4:-:-:-:2318=4,2320=4:Kodo Hide Bag
92553:4:-:-:-:5469=8,6889=3:Restocking the Larders
99050:4:A:-:-:159=1,3371=1:The Great Tree Provides
96873:5:H:-:-:247884=3:A Pain in the Neck
91753:5:-:-:-:247884=3:An Enchanting Lesson
384:5:-:cooking:-:2886=6,2894=1:Beer Basted Boar Ribs
86:5:-:-:-:769=4:Pie for Billy
96875:6:H:-:-:4231=2:Beasts of Thunder Ridge
91738:7:-:-:-:247824=1:An Apple Treat
95065:7:A:-:-:6529=1,6530=3:Fishin' Time
95217:7:-:-:-:2840=12:The Quarry's Smith
418:7:-:-:-:3172=3,3173=3,3174=3:Thelsamar Blood Sausages
92911:8:A:-:-:4363=4,4405=1,255007=8:Harvesting the Harvesters
92909:8:A:-:-:255007=14:Harvesting the Harvesters
1582:8:-:leatherworking:-:2309=5,2310=5,4239=1:Moonglow Vest
92749:9:A:-:-:4358=10:A Dynamite Plan
2178:9:-:cooking:-:5469=5:Easy Strider Living
22:9:-:-:-:723=8:Goretusk Liver Pie
38:9:-:-:-:729=3,730=3,731=3,732=3:Westfall Stew
7882:10:-:darkmoon:-:2314=3:Carnival Jerkins
385:10:-:-:-:2924=5:Crocolisk Hunting
7890:10:-:darkmoon:-:3486=7:Heavy Grinding Stone
103:10:-:-:-:814=5:Keeper of the Flame
92109:10:A:-:-:765=5,2447=5,3371=5:My First Alchemy Set
92110:10:A:-:-:730=3:My First Real Potion
1141:10:-:-:-:12238=6:The Family and the Fishing Pole
7900:10:-:darkmoon:-:11407=5:Torn Bear Pelts
6962:10:H:season:-:1179=1,17197=5:Treats for Great-father Winter
7025:10:A:season:-:1179=1,17197=5:Treats for Greatfather Winter
7895:10:-:darkmoon:-:4375=7:Whirring Bronze Gizmo
91920:10:-:-:-:730=3:Wild Eyes
7791,7792,7802,7807,7813,7820,7826,7833,99191,99196:12:-:-:city:2592=60:A Donation of Wool
94434:12:H:paladin:-:2589=10:A Lesson in Divinity
1644,1648:12:A:paladin:-:2589=10:The Tome of Divinity
5043:14:-:-:-:5075=4:Agamaggan's Agility
5042:14:-:-:-:5075=4:Agamaggan's Strength
5052:14:-:-:-:5075=1:Blood Shards of Agamaggan
6123,6128:14:-:druid:-:2449=5:Gathering the Cure
5046:14:-:-:-:5075=4:Razorhide
5045:14:-:-:-:5075=4:Rising Spirit
889:14:-:-:-:5075=10:Spirit of the Wind
5044:14:-:-:-:5075=4:Wisdom of Agamaggan
862:15:-:cooking:-:5051=8:Dig Rat Stew
1921,1961:15:-:mage:-:2589=10:Gathering Materials
86776:15:A:-:-:2841=10:Ingredients for the Forge
9267:15:-:-:-:2589=40,3371=4:Mending Old Wounds
92:15:-:-:-:1080=5,1081=5:Redridge Goulash
97291:15:H:-:-:8923=1:Unending Torment
2746:16:-:-:-:4306=3:Items of Some Consequence
93:17:-:-:-:2251=6:Dusky Crab Cakes
1073:17:-:-:-:2455=4,2458=2:Ineptitude + Chemicals = Fun
90:18:-:-:-:1015=10:Seasoned Wolf Kabobs
1838:20:-:warrior:-:3575=10:Brutal Armor
7896:20:-:darkmoon:-:9313=36:Green Fireworks
7891:20:-:darkmoon:-:3835=3:Green Iron Bracers
174:20:-:-:-:4371=1:Look to the Stars
150:20:-:-:-:1468=8:Murloc Poachers
466:20:-:-:-:3340=6:Search for Incendicite
7901:20:-:darkmoon:-:4582=5:Soft Bushy Tails
2609:20:-:rogue:-:3372=1,3421=1,4371=1:The Touch of Zanzil
7883:20:-:darkmoon:-:5739=3:The World's Largest Gnome!
288:22:-:-:-:2594=1:The Third Fleet
515:24:-:-:-:3388=1:Elixir of Agony
5421:25:-:-:-:13545=5:Fish in a Bucket
2953,4603,4604:25:-:-:-:9308=1:More Sparklematic Action
2951,4601,4602:25:-:-:-:9308=1:The Sparklematic 5200!
7793,7798,7803,7808,7814,7821,7827,7834,99192,99197:26:-:-:city:4306=60:A Donation of Silk
2948:28:-:-:-:1206=1,2842=1:Gnome Improvement
2950:28:-:-:-:1206=1,2842=1:Nogg's Ring Redo
555:28:-:-:-:3712=10,3713=1:Soothing Turtle Bisque
7321:28:-:cooking:-:3712=10,3713=1:Soothing Turtle Bisque
565:29:-:-:-:2321=1,2997=1,3719=1:Bartolo's Yeti Fur Cloak
1192:29:-:-:-:5833=4:Indurium Ore
535:29:-:-:-:3703=1:Valik
92754:30:-:-:-:13459=3:A New Need for Shadow Protection
204:30:-:-:-:2633=7:Bad Medicine
7892:30:-:darkmoon:-:7945=1:Big Black Mace
92818:30:-:-:-:3855=2:Big, No, MASSIVE Iron Axes
93224,93225:30:-:-:-:254432=5:Carved Centaur Totems
339:30:-:-:-:2725=1,2728=1,2730=1,2732=1:Chapter I
340:30:-:-:-:2734=1,2735=1,2738=1,2740=1:Chapter II
341:30:-:-:-:2742=1,2744=1,2745=1,2748=1:Chapter III
342:30:-:-:-:2749=1,2750=1,2751=1:Chapter IV
79236:30:-:-:-:4600=1:Cherry for Your Thoughts?
7884:30:-:darkmoon:-:8185=1:Crocolisk Boy and the Bearded Murloc
1712:30:-:warrior:-:3357=8:Cyclonian
1371:30:-:-:-:4392=1:Gizmo for Warug
92814:30:-:-:-:10008=1:I Need a Tailor
1948:30:-:mage:-:1529=1:Items of Power
1203:30:-:-:-:3853=1:Jarl Needs a Blade
92817:30:-:-:-:5739=1:Leather Technique
7897:30:-:darkmoon:-:11590=6:Mechanical Repair Kits
92755:30:-:-:-:11135=3:Mysterious Mysticism
705:30:-:-:-:4611=9:Pearl Diving
3639:30:-:engineering:-:4384=5,4394=20,10507=20:Show Your Work
3641,3643:30:-:engineering:-:4392=2,4407=1,10559=6:Show Your Work
1218:30:-:-:-:3713=3:Soothing Spices
9259:30:-:-:-:2604=4,4306=40:Traitor to the Bloodsail
7902:30:-:darkmoon:-:5117=5:Vibrant Plumes
2847,2854:30:-:leatherworking:-:4304=10:Wild Leather Armor
2851,2858:30:-:leatherworking:-:8153=2,8193=2,8197=2:Wild Leather Boots
2850,2857:30:-:leatherworking:-:8153=1,8175=2,8176=2:Wild Leather Helmet
2852,2859:30:-:leatherworking:-:8153=2,8191=2,8198=2:Wild Leather Leggings
2848,2855:30:-:leatherworking:-:8153=1,8173=6:Wild Leather Shoulders
82656,82657:30:-:leatherworking:-:8153=1:Wild Leather Vest
2849,2856:30:-:leatherworking:-:8153=1,8187=2,8189=2:Wild Leather Vest
4781:31:-:warlock:-:3577=1:Components for the Enchanted Gold Bloodrobe
1796:31:-:warlock:-:5770=1:Components for the Enchanted Gold Bloodrobe
2751:32:-:blacksmithing:-:2868=2,5635=2,7957=2:Barbaric Battlements
5386:32:-:-:-:13546=2:Catch of the Day
627:32:-:-:-:4278=4:Favor for Krazek
2754:32:-:blacksmithing:-:3482=2,3483=2,3851=2:Horns of Frenzy
2752:32:-:blacksmithing:-:7956=4,7958=4:On Iron Pauldrons
2753:32:-:blacksmithing:-:3835=4,3836=4,3842=2:Trampled Under Foot
703:33:-:-:-:3404=4:Barbecued Buzzard Wings
1118:35:-:-:-:5826=1:Back to Booty Bay
6610:35:-:cooking:-:7974=10,8932=20,12207=12:Clamlette Surprise
713:35:-:-:-:3829=1:Coolant Heads Prevail
714:35:-:-:-:4389=1:Gyro... What?
715:35:-:-:-:929=1,3823=1:Liquid Stone
716:35:-:-:-:2868=1:Stone Is Better than Cloth
95613:36:A:-:-:17028=5:Keeping the Light On
95982:36:-:-:-:274971=10:Not My Circus
95184:36:A:-:-:7964=8:The Sharpest of Blades
96081:36:A:-:-:4338=20:Wound Dressings
2199:37:A:-:-:2842=5:Lore for a Price
3375:37:-:-:-:1708=1,3827=1,3857=1:Replacement Phial
3842:38:-:-:-:3825=2:A Short Incubation
94974,94981:38:-:-:-:3575=12,4304=4:Key Ingredients
95162:38:H:-:-:769=10:Paletusk Harvesting
379:38:-:-:-:8483=5:Slake That Thirst
96026:38:H:-:-:3241=10:Step Two: More Rock
7794,7799,7804,7809,7817,7822,7831,7835,99193,99198:40:-:-:city:4338=60:A Donation of Mageweave
2771:40:-:blacksmithing:-:7928=1,7931=2:A Good Head On Your Shoulders
7885:40:-:darkmoon:-:15564=8:Armor Kits
5141,5145:40:-:leatherworking:-:8165=10,8203=2,8204=2:Dragonscale Leatherworking
5144,5146:40:-:leatherworking:-:7075=2,7077=2,7079=2,7081=2:Elemental Leatherworking
7903:40:-:darkmoon:-:11404=10:Evil Bat Eyes
8222:40:-:darkmoon:-:19933=10:Glowing Scorpid Blood
9266:40:-:-:-:3857=4,14047=40:Making Amends
7941:40:-:darkmoon:-:15564=8:More Armor Kits
7943:40:-:darkmoon:-:11404=10:More Bat Eyes
7939:40:-:darkmoon:-:12644=8:More Dense Grinding Stones
8223:40:-:darkmoon:-:19933=10:More Glowing Scorpid Blood
7942:40:-:darkmoon:-:15994=6:More Thorium Widgets
7893:40:-:darkmoon:-:12644=8:Rituals of Strength
2761:40:-:blacksmithing:-:3575=40,3860=40:Smelt On, Smelt Off
50:40:-:-:-:6037=1:Sweet Amber
5283,5301,85712,85713:40:-:blacksmithing:-:7935=1,7936=2,7937=4:The Art of the Armorsmith
2763:40:-:blacksmithing:-:3860=40,3864=4:The Art of the Imbue
2762:40:-:blacksmithing:-:3860=40,6037=5:The Great Silver Deceiver
8763,8799:40:-:season:-:8150=1:The Hero of the Day
2773:40:-:blacksmithing:-:7927=1,7930=2:The Mithril Kid
2756:40:-:blacksmithing:-:7922=4,7963=4:The Old Ways
2758,80241:40:-:blacksmithing:-:6040=6:The Origins of Smithing
4083:40:-:-:-:3577=20,6037=10,7910=2:The Spectral Chalice
5284,5302:40:-:blacksmithing:-:3853=4,3855=4,7941=2,7945=2:The Way of the Weaponsmith
82665:40:-:blacksmithing:-:3855=4,7941=2,7945=2:The Way of the Weaponsmith
2772:40:-:blacksmithing:-:7926=1,7933=2:The World At Your Feet
7898:40:-:darkmoon:-:15994=6:Thorium Widget
2880,2881:40:-:-:-:9259=5:Troll Necklace Bounty
9268:40:-:-:-:3466=4,4338=40:War at Sea
1707,1878:40:-:-:-:8483=5:Water Pouch Bounty
81:42:-:-:-:8685=1:Ripple Delivery
4449:43:-:-:-:4306=15:Caught!
4451:43:-:-:-:11818=1:The Key to Freedom
7842:44:-:-:-:4589=10:Another Message to the Wildhammer
2583:45:-:-:-:8392=3,8393=2,8394=1:A Boar's Vitality
3381:45:-:-:-:10450=2:A Meeting with the Master
3501:45:-:-:-:10593=1:Everything Counts In Large Amounts
92067:45:-:-:-:249695=1:Feeding Time!
2602:45:-:-:-:8394=10,8396=2:Infallible Mind
3502:45:-:-:-:10593=1:One Draenei's Junk...
2582:45:-:-:-:8391=3,8392=2,8393=1:Rage of Ages
2586:45:-:-:-:8392=1,8393=3,8396=2:Salt of the Scorpok
2581:45:-:-:-:8391=3,8392=2,8393=1:Snickerfang Jowls
2584:45:-:-:-:8392=3,8393=2,8394=1:Spirit of the Boar
2604:45:-:-:-:8391=2,8396=10:Spiritual Domination
2601:45:-:-:-:8394=10,8396=2:The Basilisk's Bite
2585:45:-:-:-:8392=1,8393=3,8396=2:The Decisive Striker
93685:45:-:-:-:8244=1:To Serve Kum'isha
2603:45:-:-:-:8391=2,8396=10:Vulture's Vigor
89228,91610:45:-:-:-:13755=10:Winter Frontier Fishery
4385:47:-:-:-:11186=10,11188=10:Crystal Charge
4382:47:-:-:-:11184=10,11185=10:Crystal Force
4381:47:-:-:-:11185=10,11188=10:Crystal Restore
4386:47:-:-:-:11184=10,11188=10:Crystal Spire
4383:47:-:-:-:11185=10,11186=10:Crystal Ward
4384:47:-:-:-:11184=10,11186=10:Crystal Yield
4284:47:-:-:-:11184=7,11185=7,11186=7,11188=7:Crystals of Power
3785,3786:47:-:-:-:11040=10:Morrowgrain Research
3803:47:-:-:-:11040=10:Morrowgrain to Darnassus
3792:47:-:-:-:11040=5:Morrowgrain to Feathermoon Stronghold
3804:47:-:-:-:11040=10:Morrowgrain to Thunder Bluff
3791:47:-:-:-:11040=10:The Mystery of Morrowgrain
3761,3764:47:-:-:-:11018=20:Un'Goro Soil
4244:48:-:-:-:10561=1:Chasing A-Me 01
5886,5891:48:-:-:-:11174=1:Salve via Disenchanting
7795,7800,7805,7811,7818,7823,7824,7836,99194,99199:50:-:-:city:14047=60:A Donation of Runecloth
7796,7801,7806,7812:50:-:-:city:14047=20:Additional Runecloth
8419:50:-:warlock:-:14256=1:An Imp's Request
4726:50:-:-:-:12284=1:Broodling Essence
4496:50:-:-:-:11018=5:Bungle in the Jungle
5221:50:-:-:-:14047=4:Dalson's Tears Cauldron
8410:50:-:shaman:-:7067=1,7068=1,7069=1,7070=1:Elemental Mastery
7649:50:-:blacksmithing:-:18769=1:Enchanted Thorium Platemail: Volume I
7650:50:-:blacksmithing:-:18770=1:Enchanted Thorium Platemail: Volume II
7651:50:-:blacksmithing:-:18771=1:Enchanted Thorium Platemail: Volume III
5218:50:-:-:-:14047=4:Felstone Field Cauldron
5227:50:-:-:-:14047=4:Gahrron's Withering Cauldron
8420:50:-:warlock:-:14256=1:Hot and Itchy
7653:50:-:blacksmithing:-:12359=20:Imperial Plate Belt
7654:50:-:blacksmithing:-:12359=40:Imperial Plate Boots
7655:50:-:blacksmithing:-:12359=20:Imperial Plate Bracer
7656:50:-:blacksmithing:-:12359=60:Imperial Plate Chest
7657:50:-:blacksmithing:-:12359=50:Imperial Plate Helm
7658:50:-:blacksmithing:-:12359=60:Imperial Plate Leggings
7659:50:-:blacksmithing:-:12359=20:Imperial Plate Shoulders
4481:50:-:-:enchant:11733=1,11754=1:Libram of Constitution
4483:50:-:-:enchant:11736=1,11754=1:Libram of Resilience
4463:50:-:-:enchant:11732=1,11754=1:Libram of Rumination
4482:50:-:-:enchant:11734=1,11754=1:Libram of Tenacity
4484:50:-:-:enchant:11737=1,11754=1:Libram of Voracity
8411:50:-:shaman:-:7067=1,7068=1,7069=1,7070=1:Mastering the Elements
4810:50:-:-:-:12445=1:Return to Tinkee
6031:50:-:-:-:14047=30:Runecloth
6032:50:-:-:-:14342=2:Sacred Cloth
8256:50:-:priest:-:7972=1:The Ichor of Undeath
4201:50:-:-:-:8846=4:The Love Potion
5224:50:-:-:-:14047=4:Writhing Haunt Cauldron
7341:52:-:-:-:15997=200:A Fair Trade
7342:52:-:-:-:15997=200:Arrows Are For Sissies
5247:53:-:-:-:12655=1:Fragments of the Past
8287:54:-:-:-:20405=1:A Terrible Purpose
92189:54:A:-:-:12404=2,12644=2:Back to the Grind
7499:54:-:-:-:18357=1:Codex of Defense
7505:54:-:-:-:18363=1:Frost Shock and You
7498:54:-:-:-:18356=1:Garona: A Study on Stealth and Treachery
7502:54:-:-:-:18360=1:Harnessing Shadows
7504:54:-:-:-:18362=1:Holy Bologna: What the Light Won't Tell You
91564:54:A:-:-:10561=2,11590=1:Itching for a Fixing
8317:54:-:cooking:-:20452=10:Kitchen Assistance
90854:54:H:-:-:15407=1,15564=2:Leather for Inclement Weather
98685:54:-:-:-:12363=1,14344=2,18335=1,282712=1:Libram of Binding
7484:54:-:-:enchant:14344=4,18333=1,18335=1:Libram of Focus
7485:54:-:-:enchant:14344=2,18334=1,18335=1:Libram of Protection
7483:54:-:-:enchant:14344=2,18332=1,18335=1:Libram of Rapidity
92433,97119:54:-:-:-:250065=6:Now We're Cooking
8324:54:-:-:-:20404=10:Still Believing
6026:54:-:-:-:10560=8,10562=8,11128=1,12359=2:That's Asking A Lot
7500:54:-:-:-:18358=1:The Arcanist's Cookbook
7506:54:-:-:-:18364=1:The Emerald Dream...
7503:54:-:-:-:18361=1:The Greatest Race of Hunters
7501:54:-:-:-:18359=1:The Light and How To Swing It
8279:54:-:-:-:20394=1,20395=1,20396=1:The Twilight Lexicon
95769:54:H:-:-:14048=6:Threading a Solution
8323:54:-:-:-:20404=10:True Believers
97327:55:-:-:-:273050=5:Blackmaw Pouches
5124,84495:55:-:-:-:7078=2,7910=4,12655=6:Fiery Plate Gauntlets
4806:55:-:-:-:12436=3:Frostmaul E'ko
4801:55:-:-:-:12430=3:Frostsaber E'ko
4805:55:-:-:-:12435=3:Ice Thistle E'ko
4803:55:-:-:-:12432=3:Shardtooth E'ko
5122:55:-:-:-:12845=1:The Medallion of Faith
4807:55:-:-:-:12433=3:Wildkin E'ko
4802:55:-:-:-:12431=3:Winterfall E'ko
1193:56:-:-:-:3829=1,15994=1:A Broken Trap
5518,5519:56:-:-:-:8170=8,14048=4,14341=2:The Gordok Ogre Suit
5068:57:-:-:-:12360=5,12731=1:Breastplate of Bloodthirst
5166:57:-:-:-:12607=10:Breastplate of the Chromatic Flight
5063:57:-:-:-:12363=8,12731=1:Cap of the Scarlet Savant
4734:57:-:-:-:12286=1:Egg Freezing
5067:57:-:-:-:12360=5,12731=1:Leggings of Arcana
5167:57:-:-:-:12607=10:Legplates of the Chromatic Defier
4742:57:-:-:-:12219=1:Seal of Ascension
8318:57:-:-:-:20404=10:Secret Communication
8928:58:-:-:tier05:21939=1:A Shifty Merchant
8905,8913,84147,84155:58:-:druid:tier05:16714=1:An Earnest Proposition
8906,8914,84148,84156:58:-:hunter:tier05:16681=1:An Earnest Proposition
8907,84149,84157:58:-:mage:tier05:16683=1:An Earnest Proposition
8908,84150,97411:58:-:paladin:tier05:16722=1:An Earnest Proposition
8909,8916,84151,84158:58:-:priest:tier05:16697=1:An Earnest Proposition
8910,8917,84152,84159:58:-:rogue:tier05:16710=1:An Earnest Proposition
8918,84160,97447:58:-:shaman:tier05:16671=1:An Earnest Proposition
8911,8919,84153,84161:58:-:warlock:tier05:16703=1:An Earnest Proposition
8912,8920,84154,84162:58:-:warrior:tier05:16735=1:An Earnest Proposition
8947:58:-:-:tier05:11371=3,12810=20,14342=3,15407=4:Anthion's Strange Request
8994:58:-:-:tier05:13512=1:Final Preparations
8926,8927,84163,84171:58:-:druid:tier05:16716=1,16717=1:Just Compensation
8931,8938,84164,84172:58:-:hunter:tier05:16676=1,16680=1:Just Compensation
8932,8939,84165,84173:58:-:mage:tier05:16684=1,16685=1:Just Compensation
8933,84166,97412:58:-:paladin:tier05:16723=1,16724=1:Just Compensation
8934,8940,84167,84174:58:-:priest:tier05:16692=1,16696=1:Just Compensation
8935,8941,84168,84175:58:-:rogue:tier05:16712=1,16713=1:Just Compensation
8942,84176,97448:58:-:shaman:tier05:16672=1,16673=1:Just Compensation
8936,8943,84169,84177:58:-:warlock:tier05:16702=1,16705=1:Just Compensation
8937,8944,84170,84178:58:-:warrior:tier05:16736=1,16737=1:Just Compensation
7667,97168:58:-:shaman:-:12800=1,18335=1:Material Assistance
8921:58:-:-:tier05:13423=10,16006=1,16203=4:The Ectoplasmic Distiller
8950:58:-:-:tier05:14344=8,20520=4:The Instigator's Enchantment
97235:60:-:-:-:12655=8:A Ring of Gems
7630:60:-:warlock:mount:12360=3:Arcanite
7626:60:-:warlock:mount:9264=10:Bell of Dethmoora
7642,97179:60:-:paladin:mount:8836=10,12360=6,14047=40:Collection of Goods
7628:60:-:warlock:mount:15416=35:Doomsday Candle
8332:60:-:-:-:14344=1:Dukes of the Council
7629:60:-:warlock:mount:18688=1:Imp Delivery
7645,97186:60:-:paladin:mount:13724=20:Manna-Enriched Horse Feed
7507:60:-:-:-:18401=1:Nostro's Compendium
96266:60:-:-:-:12360=2,16203=1:Secret of the Barrow Deeps
7646,97184:60:-:paladin:mount:12800=1,18335=1:The Divination Scryer
7627:60:-:warlock:mount:11370=25,14344=6:Wheel of the Black March
]],
}
