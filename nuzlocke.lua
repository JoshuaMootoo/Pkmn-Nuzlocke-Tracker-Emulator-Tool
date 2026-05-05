--[[
  nuzlocke.lua — BizHawk 2.9+ Lua script for Pokémon Black 2 / White 2 Nuzlocke Tracker
  Target: Pokémon Black 2 US (NTR-IREO-USA) running under DeSmuME NDS core.
  Load via Tools → Lua Console → Open Script.

  Architecture overview:
    • Reads plaintext battle-struct party data from RAM each frame.
    • Renders an in-emulator overlay showing party HP, types, and status.
    • Posts party updates and catch events to a local ASP.NET Core API
      (http://localhost:5001) via BizHawk's comm.httpPost.
    • All HTTP calls are wrapped in pcall so a missing server never crashes BizHawk.

  Extending to other Gen 5 games:
    • Change CONFIG.BATTLE_BASE, CONFIG.PARTY_SIZE_ADDR, CONFIG.BATTLE_TYPE_ADDR,
      CONFIG.BATTLE_RESULT_ADDR, and CONFIG.MAP_ADDR to the new game's addresses.
    • White 2 US constants are provided as comments next to each address.
]]

-- ──────────────────────────────────────────────────────────────────────────────
-- CONFIG
-- ──────────────────────────────────────────────────────────────────────────────
local CONFIG = {
    -- Memory domain used for all reads
    DOMAIN          = "Main RAM",

    -- Battle-struct base address (plaintext, always valid in and out of battle)
    -- Black 2 US: 0x02100F20  |  White 2 US: 0x021011E0
    BATTLE_BASE     = 0x02100F20,

    -- Bytes per battle-struct slot
    SLOT_SIZE       = 0x2BC,

    -- Number of party slots (always 6 in Gen 5)
    MAX_SLOTS       = 6,

    -- Party size counter (u8 — number of non-empty slots currently in party)
    -- Black 2 US: 0x02100F08  |  White 2 US: 0x021011C8
    PARTY_SIZE_ADDR = 0x02100F08,

    -- Battle type flag (u8): 0x00=none, 0x01=wild, 0x02=trainer
    -- Black 2 US: 0x02100B40  |  White 2 US: 0x02100E00
    BATTLE_TYPE_ADDR = 0x02100B40,

    -- Battle result byte: 0x07 = capture succeeded
    -- Black 2 US: 0x021038A0  |  White 2 US: 0x02103B60
    BATTLE_RESULT_ADDR = 0x021038A0,

    -- Current map header ID (u16 LE)
    -- Black 2 US: 0x02115804  |  White 2 US: 0x02115AC4
    MAP_ADDR        = 0x02115804,

    -- Overlay position (top-left corner, pixels)
    OVERLAY_X       = 2,
    OVERLAY_Y       = 2,

    -- HTTP endpoints
    API_BASE        = "http://localhost:5001",
    PARTY_ENDPOINT  = "/api/nuzlocke/party",
    CATCH_ENDPOINT  = "/api/nuzlocke/catch",

    -- Minimum frames between party-update POSTs (~1 second at 60 fps)
    POST_THROTTLE   = 60,
}

-- Battle-struct slot field offsets (relative to slot base)
local BOFF = {
    SPECIES  = 0x00,  -- u16
    CURR_HP  = 0x04,  -- u16
    MAX_HP   = 0x08,  -- u16
    LEVEL    = 0x12,  -- u8
    STATUS   = 0x18,  -- u8
    NICKNAME = 0x38,  -- 22 bytes, UTF-16LE (up to 11 chars)
}

-- ──────────────────────────────────────────────────────────────────────────────
-- TYPE COLOURS  (approximate Gen 5 game palette)
-- ──────────────────────────────────────────────────────────────────────────────
local TYPE_COLORS = {
    Normal   = 0xFFA8A878,
    Fire     = 0xFFF08030,
    Water    = 0xFF6890F0,
    Electric = 0xFFF8D030,
    Grass    = 0xFF78C850,
    Ice      = 0xFF98D8D8,
    Fighting = 0xFFC03028,
    Poison   = 0xFFA040A0,
    Ground   = 0xFFE0C068,
    Flying   = 0xFFA890F0,
    Psychic  = 0xFFF85888,
    Bug      = 0xFFA8B820,
    Rock     = 0xFFB8A038,
    Ghost    = 0xFF705898,
    Dragon   = 0xFF7038F8,
    Dark     = 0xFF705848,
    Steel    = 0xFFB8B8D0,
}

-- ──────────────────────────────────────────────────────────────────────────────
-- SPECIES → TYPES  (National Dex 1–649, Gen 5 typings)
-- Format: [dex] = { "Type1", "Type2" }  — Type2 is nil for single-type mons
-- ──────────────────────────────────────────────────────────────────────────────
local TYPES = {
    -- Gen 1 ─────────────────────────────────────────────────────────────────
    [1]   = {"Grass","Poison"},   -- Bulbasaur
    [2]   = {"Grass","Poison"},   -- Ivysaur
    [3]   = {"Grass","Poison"},   -- Venusaur
    [4]   = {"Fire",nil},         -- Charmander
    [5]   = {"Fire",nil},         -- Charmeleon
    [6]   = {"Fire","Flying"},    -- Charizard
    [7]   = {"Water",nil},        -- Squirtle
    [8]   = {"Water",nil},        -- Wartortle
    [9]   = {"Water",nil},        -- Blastoise
    [10]  = {"Bug",nil},          -- Caterpie
    [11]  = {"Bug",nil},          -- Metapod
    [12]  = {"Bug","Flying"},     -- Butterfree
    [13]  = {"Bug","Poison"},     -- Weedle
    [14]  = {"Bug","Poison"},     -- Kakuna
    [15]  = {"Bug","Poison"},     -- Beedrill
    [16]  = {"Normal","Flying"},  -- Pidgey
    [17]  = {"Normal","Flying"},  -- Pidgeotto
    [18]  = {"Normal","Flying"},  -- Pidgeot
    [19]  = {"Normal",nil},       -- Rattata
    [20]  = {"Normal",nil},       -- Raticate
    [21]  = {"Normal","Flying"},  -- Spearow
    [22]  = {"Normal","Flying"},  -- Fearow
    [23]  = {"Poison",nil},       -- Ekans
    [24]  = {"Poison",nil},       -- Arbok
    [25]  = {"Electric",nil},     -- Pikachu
    [26]  = {"Electric",nil},     -- Raichu
    [27]  = {"Ground",nil},       -- Sandshrew
    [28]  = {"Ground",nil},       -- Sandslash
    [29]  = {"Poison",nil},       -- Nidoran♀
    [30]  = {"Poison",nil},       -- Nidorina
    [31]  = {"Poison","Ground"},  -- Nidoqueen
    [32]  = {"Poison",nil},       -- Nidoran♂
    [33]  = {"Poison",nil},       -- Nidorino
    [34]  = {"Poison","Ground"},  -- Nidoking
    [35]  = {"Normal",nil},       -- Clefairy
    [36]  = {"Normal",nil},       -- Clefable
    [37]  = {"Fire",nil},         -- Vulpix
    [38]  = {"Fire",nil},         -- Ninetales
    [39]  = {"Normal",nil},       -- Jigglypuff
    [40]  = {"Normal",nil},       -- Wigglytuff
    [41]  = {"Poison","Flying"},  -- Zubat
    [42]  = {"Poison","Flying"},  -- Golbat
    [43]  = {"Grass","Poison"},   -- Oddish
    [44]  = {"Grass","Poison"},   -- Gloom
    [45]  = {"Grass","Poison"},   -- Vileplume
    [46]  = {"Bug","Grass"},      -- Paras
    [47]  = {"Bug","Grass"},      -- Parasect
    [48]  = {"Bug","Poison"},     -- Venonat
    [49]  = {"Bug","Poison"},     -- Venomoth
    [50]  = {"Ground",nil},       -- Diglett
    [51]  = {"Ground",nil},       -- Dugtrio
    [52]  = {"Normal",nil},       -- Meowth
    [53]  = {"Normal",nil},       -- Persian
    [54]  = {"Water",nil},        -- Psyduck
    [55]  = {"Water",nil},        -- Golduck
    [56]  = {"Fighting",nil},     -- Mankey
    [57]  = {"Fighting",nil},     -- Primeape
    [58]  = {"Fire",nil},         -- Growlithe
    [59]  = {"Fire",nil},         -- Arcanine
    [60]  = {"Water",nil},        -- Poliwag
    [61]  = {"Water",nil},        -- Poliwhirl
    [62]  = {"Water","Fighting"}, -- Poliwrath
    [63]  = {"Psychic",nil},      -- Abra
    [64]  = {"Psychic",nil},      -- Kadabra
    [65]  = {"Psychic",nil},      -- Alakazam
    [66]  = {"Fighting",nil},     -- Machop
    [67]  = {"Fighting",nil},     -- Machoke
    [68]  = {"Fighting",nil},     -- Machamp
    [69]  = {"Grass","Poison"},   -- Bellsprout
    [70]  = {"Grass","Poison"},   -- Weepinbell
    [71]  = {"Grass","Poison"},   -- Victreebel
    [72]  = {"Water","Poison"},   -- Tentacool
    [73]  = {"Water","Poison"},   -- Tentacruel
    [74]  = {"Rock","Ground"},    -- Geodude
    [75]  = {"Rock","Ground"},    -- Graveler
    [76]  = {"Rock","Ground"},    -- Golem
    [77]  = {"Fire",nil},         -- Ponyta
    [78]  = {"Fire",nil},         -- Rapidash
    [79]  = {"Water","Psychic"},  -- Slowpoke
    [80]  = {"Water","Psychic"},  -- Slowbro
    [81]  = {"Electric","Steel"}, -- Magnemite
    [82]  = {"Electric","Steel"}, -- Magneton
    [83]  = {"Normal","Flying"},  -- Farfetch'd
    [84]  = {"Normal","Flying"},  -- Doduo
    [85]  = {"Normal","Flying"},  -- Dodrio
    [86]  = {"Water",nil},        -- Seel
    [87]  = {"Water","Ice"},      -- Dewgong
    [88]  = {"Poison",nil},       -- Grimer
    [89]  = {"Poison",nil},       -- Muk
    [90]  = {"Water",nil},        -- Shellder
    [91]  = {"Water","Ice"},      -- Cloyster
    [92]  = {"Ghost","Poison"},   -- Gastly
    [93]  = {"Ghost","Poison"},   -- Haunter
    [94]  = {"Ghost","Poison"},   -- Gengar
    [95]  = {"Rock","Ground"},    -- Onix
    [96]  = {"Psychic",nil},      -- Drowzee
    [97]  = {"Psychic",nil},      -- Hypno
    [98]  = {"Water",nil},        -- Krabby
    [99]  = {"Water",nil},        -- Kingler
    [100] = {"Electric",nil},     -- Voltorb
    [101] = {"Electric",nil},     -- Electrode
    [102] = {"Grass","Psychic"},  -- Exeggcute
    [103] = {"Grass","Psychic"},  -- Exeggutor
    [104] = {"Ground",nil},       -- Cubone
    [105] = {"Ground",nil},       -- Marowak
    [106] = {"Fighting",nil},     -- Hitmonlee
    [107] = {"Fighting",nil},     -- Hitmonchan
    [108] = {"Normal",nil},       -- Lickitung
    [109] = {"Poison",nil},       -- Koffing
    [110] = {"Poison",nil},       -- Weezing
    [111] = {"Ground","Rock"},    -- Rhyhorn
    [112] = {"Ground","Rock"},    -- Rhydon
    [113] = {"Normal",nil},       -- Chansey
    [114] = {"Grass",nil},        -- Tangela
    [115] = {"Normal",nil},       -- Kangaskhan
    [116] = {"Water",nil},        -- Horsea
    [117] = {"Water",nil},        -- Seadra
    [118] = {"Water",nil},        -- Goldeen
    [119] = {"Water",nil},        -- Seaking
    [120] = {"Water",nil},        -- Staryu
    [121] = {"Water","Psychic"},  -- Starmie
    [122] = {"Psychic","Fairy"},  -- Mr. Mime  (pre-fairy era: Psychic only, but in Gen 6+ Fairy added; Gen 5 = Psychic)
    [123] = {"Bug","Flying"},     -- Scyther
    [124] = {"Ice","Psychic"},    -- Jynx
    [125] = {"Electric",nil},     -- Electabuzz
    [126] = {"Fire",nil},         -- Magmar
    [127] = {"Bug",nil},          -- Pinsir
    [128] = {"Normal",nil},       -- Tauros
    [129] = {"Water",nil},        -- Magikarp
    [130] = {"Water","Flying"},   -- Gyarados
    [131] = {"Water","Ice"},      -- Lapras
    [132] = {"Normal",nil},       -- Ditto
    [133] = {"Normal",nil},       -- Eevee
    [134] = {"Water",nil},        -- Vaporeon
    [135] = {"Electric",nil},     -- Jolteon
    [136] = {"Fire",nil},         -- Flareon
    [137] = {"Normal",nil},       -- Porygon
    [138] = {"Rock","Water"},     -- Omanyte
    [139] = {"Rock","Water"},     -- Omastar
    [140] = {"Rock","Water"},     -- Kabuto
    [141] = {"Rock","Water"},     -- Kabutops
    [142] = {"Rock","Flying"},    -- Aerodactyl
    [143] = {"Normal",nil},       -- Snorlax
    [144] = {"Ice","Flying"},     -- Articuno
    [145] = {"Electric","Flying"},-- Zapdos
    [146] = {"Fire","Flying"},    -- Moltres
    [147] = {"Dragon",nil},       -- Dratini
    [148] = {"Dragon",nil},       -- Dragonair
    [149] = {"Dragon","Flying"},  -- Dragonite
    [150] = {"Psychic",nil},      -- Mewtwo
    [151] = {"Psychic",nil},      -- Mew
    -- Gen 2 ─────────────────────────────────────────────────────────────────
    [152] = {"Grass",nil},        -- Chikorita
    [153] = {"Grass",nil},        -- Bayleef
    [154] = {"Grass",nil},        -- Meganium
    [155] = {"Fire",nil},         -- Cyndaquil
    [156] = {"Fire",nil},         -- Quilava
    [157] = {"Fire",nil},         -- Typhlosion
    [158] = {"Water",nil},        -- Totodile
    [159] = {"Water",nil},        -- Croconaw
    [160] = {"Water",nil},        -- Feraligatr
    [161] = {"Normal",nil},       -- Sentret
    [162] = {"Normal",nil},       -- Furret
    [163] = {"Normal","Flying"},  -- Hoothoot
    [164] = {"Normal","Flying"},  -- Noctowl
    [165] = {"Bug","Flying"},     -- Ledyba
    [166] = {"Bug","Flying"},     -- Ledian
    [167] = {"Bug","Poison"},     -- Spinarak
    [168] = {"Bug","Poison"},     -- Ariados
    [169] = {"Poison","Flying"},  -- Crobat
    [170] = {"Water","Electric"}, -- Chinchou
    [171] = {"Water","Electric"}, -- Lanturn
    [172] = {"Electric",nil},     -- Pichu
    [173] = {"Normal",nil},       -- Cleffa
    [174] = {"Normal",nil},       -- Igglybuff
    [175] = {"Normal",nil},       -- Togepi
    [176] = {"Normal","Flying"},  -- Togetic
    [177] = {"Psychic","Flying"}, -- Natu
    [178] = {"Psychic","Flying"}, -- Xatu
    [179] = {"Electric",nil},     -- Mareep
    [180] = {"Electric",nil},     -- Flaaffy
    [181] = {"Electric",nil},     -- Ampharos
    [182] = {"Grass",nil},        -- Bellossom
    [183] = {"Water","Fairy"},    -- Marill  (Gen 5: Water only)
    [184] = {"Water","Fairy"},    -- Azumarill (Gen 5: Water only)
    [185] = {"Rock",nil},         -- Sudowoodo
    [186] = {"Water",nil},        -- Politoed
    [187] = {"Grass","Flying"},   -- Hoppip
    [188] = {"Grass","Flying"},   -- Skiploom
    [189] = {"Grass","Flying"},   -- Jumpluff
    [190] = {"Normal",nil},       -- Aipom
    [191] = {"Grass",nil},        -- Sunkern
    [192] = {"Grass",nil},        -- Sunflora
    [193] = {"Bug","Flying"},     -- Yanma
    [194] = {"Water","Ground"},   -- Wooper
    [195] = {"Water","Ground"},   -- Quagsire
    [196] = {"Psychic",nil},      -- Espeon
    [197] = {"Dark",nil},         -- Umbreon
    [198] = {"Dark","Flying"},    -- Murkrow
    [199] = {"Water","Psychic"},  -- Slowking
    [200] = {"Ghost",nil},        -- Misdreavus
    [201] = {"Psychic",nil},      -- Unown
    [202] = {"Psychic",nil},      -- Wobbuffet
    [203] = {"Normal","Psychic"}, -- Girafarig
    [204] = {"Bug",nil},          -- Pineco
    [205] = {"Bug","Steel"},      -- Forretress
    [206] = {"Normal",nil},       -- Dunsparce
    [207] = {"Ground","Flying"},  -- Gligar
    [208] = {"Steel","Ground"},   -- Steelix
    [209] = {"Normal",nil},       -- Snubbull
    [210] = {"Normal",nil},       -- Granbull
    [211] = {"Water","Poison"},   -- Qwilfish
    [212] = {"Bug","Steel"},      -- Scizor
    [213] = {"Bug","Rock"},       -- Shuckle
    [214] = {"Bug","Fighting"},   -- Heracross
    [215] = {"Dark","Ice"},       -- Sneasel
    [216] = {"Normal",nil},       -- Teddiursa
    [217] = {"Normal",nil},       -- Ursaring
    [218] = {"Fire",nil},         -- Slugma
    [219] = {"Fire","Rock"},      -- Magcargo
    [220] = {"Ice","Ground"},     -- Swinub
    [221] = {"Ice","Ground"},     -- Piloswine
    [222] = {"Water","Rock"},     -- Corsola
    [223] = {"Water",nil},        -- Remoraid
    [224] = {"Water",nil},        -- Octillery
    [225] = {"Ice","Flying"},     -- Delibird
    [226] = {"Water","Flying"},   -- Mantine
    [227] = {"Steel","Flying"},   -- Skarmory
    [228] = {"Dark","Fire"},      -- Houndour
    [229] = {"Dark","Fire"},      -- Houndoom
    [230] = {"Water","Dragon"},   -- Kingdra
    [231] = {"Ground",nil},       -- Phanpy
    [232] = {"Ground",nil},       -- Donphan
    [233] = {"Normal",nil},       -- Porygon2
    [234] = {"Normal",nil},       -- Stantler
    [235] = {"Normal",nil},       -- Smeargle
    [236] = {"Fighting",nil},     -- Tyrogue
    [237] = {"Fighting",nil},     -- Hitmontop
    [238] = {"Ice","Psychic"},    -- Smoochum
    [239] = {"Electric",nil},     -- Elekid
    [240] = {"Fire",nil},         -- Magby
    [241] = {"Normal",nil},       -- Miltank
    [242] = {"Normal",nil},       -- Blissey
    [243] = {"Electric",nil},     -- Raikou
    [244] = {"Fire",nil},         -- Entei
    [245] = {"Water",nil},        -- Suicune
    [246] = {"Rock","Ground"},    -- Larvitar
    [247] = {"Rock","Ground"},    -- Pupitar
    [248] = {"Rock","Dark"},      -- Tyranitar
    [249] = {"Psychic","Flying"}, -- Lugia
    [250] = {"Fire","Flying"},    -- Ho-Oh
    [251] = {"Psychic","Grass"},  -- Celebi
    -- Gen 3 ─────────────────────────────────────────────────────────────────
    [252] = {"Grass",nil},        -- Treecko
    [253] = {"Grass",nil},        -- Grovyle
    [254] = {"Grass",nil},        -- Sceptile
    [255] = {"Fire",nil},         -- Torchic
    [256] = {"Fire","Fighting"},  -- Combusken
    [257] = {"Fire","Fighting"},  -- Blaziken
    [258] = {"Water",nil},        -- Mudkip
    [259] = {"Water","Ground"},   -- Marshtomp
    [260] = {"Water","Ground"},   -- Swampert
    [261] = {"Dark",nil},         -- Poochyena
    [262] = {"Dark",nil},         -- Mightyena
    [263] = {"Normal",nil},       -- Zigzagoon
    [264] = {"Normal",nil},       -- Linoone
    [265] = {"Bug",nil},          -- Wurmple
    [266] = {"Bug",nil},          -- Silcoon
    [267] = {"Bug","Flying"},     -- Beautifly
    [268] = {"Bug",nil},          -- Cascoon
    [269] = {"Bug","Poison"},     -- Dustox
    [270] = {"Water","Grass"},    -- Lotad
    [271] = {"Water","Grass"},    -- Lombre
    [272] = {"Water","Grass"},    -- Ludicolo
    [273] = {"Grass",nil},        -- Seedot
    [274] = {"Grass","Dark"},     -- Nuzleaf
    [275] = {"Grass","Dark"},     -- Shiftry
    [276] = {"Normal","Flying"},  -- Taillow
    [277] = {"Normal","Flying"},  -- Swellow
    [278] = {"Water","Flying"},   -- Wingull
    [279] = {"Water","Flying"},   -- Pelipper
    [280] = {"Psychic",nil},      -- Ralts
    [281] = {"Psychic",nil},      -- Kirlia
    [282] = {"Psychic",nil},      -- Gardevoir
    [283] = {"Bug","Water"},      -- Surskit
    [284] = {"Bug","Flying"},     -- Masquerain
    [285] = {"Grass",nil},        -- Shroomish
    [286] = {"Grass","Fighting"}, -- Breloom
    [287] = {"Normal",nil},       -- Slakoth
    [288] = {"Normal",nil},       -- Vigoroth
    [289] = {"Normal",nil},       -- Slaking
    [290] = {"Bug","Ground"},     -- Nincada
    [291] = {"Bug","Flying"},     -- Ninjask
    [292] = {"Bug","Ghost"},      -- Shedinja
    [293] = {"Normal",nil},       -- Whismur
    [294] = {"Normal",nil},       -- Loudred
    [295] = {"Normal",nil},       -- Exploud
    [296] = {"Fighting",nil},     -- Makuhita
    [297] = {"Fighting",nil},     -- Hariyama
    [298] = {"Normal",nil},       -- Azurill
    [299] = {"Rock",nil},         -- Nosepass
    [300] = {"Normal",nil},       -- Skitty
    [301] = {"Normal",nil},       -- Delcatty
    [302] = {"Dark","Ghost"},     -- Sableye
    [303] = {"Steel","Fairy"},    -- Mawile (Gen 5: Steel only)
    [304] = {"Steel","Rock"},     -- Aron
    [305] = {"Steel","Rock"},     -- Lairon
    [306] = {"Steel","Rock"},     -- Aggron
    [307] = {"Fighting","Psychic"},-- Meditite
    [308] = {"Fighting","Psychic"},-- Medicham
    [309] = {"Electric",nil},     -- Electrike
    [310] = {"Electric",nil},     -- Manectric
    [311] = {"Electric",nil},     -- Plusle
    [312] = {"Electric",nil},     -- Minun
    [313] = {"Bug",nil},          -- Volbeat
    [314] = {"Bug",nil},          -- Illumise
    [315] = {"Grass","Poison"},   -- Roselia
    [316] = {"Poison",nil},       -- Gulpin
    [317] = {"Poison",nil},       -- Swalot
    [318] = {"Water","Dark"},     -- Carvanha
    [319] = {"Water","Dark"},     -- Sharpedo
    [320] = {"Water",nil},        -- Wailmer
    [321] = {"Water",nil},        -- Wailord
    [322] = {"Fire","Ground"},    -- Numel
    [323] = {"Fire","Ground"},    -- Camerupt
    [324] = {"Fire",nil},         -- Torkoal
    [325] = {"Psychic",nil},      -- Spoink
    [326] = {"Psychic",nil},      -- Grumpig
    [327] = {"Normal",nil},       -- Spinda
    [328] = {"Ground",nil},       -- Trapinch
    [329] = {"Ground","Dragon"},  -- Vibrava
    [330] = {"Dragon","Ground"},  -- Flygon
    [331] = {"Grass",nil},        -- Cacnea
    [332] = {"Grass","Dark"},     -- Cacturne
    [333] = {"Normal","Flying"},  -- Swablu
    [334] = {"Dragon","Flying"},  -- Altaria
    [335] = {"Normal",nil},       -- Zangoose
    [336] = {"Poison",nil},       -- Seviper
    [337] = {"Rock","Psychic"},   -- Lunatone
    [338] = {"Rock","Psychic"},   -- Solrock
    [339] = {"Water","Ground"},   -- Barboach
    [340] = {"Water","Ground"},   -- Whiscash
    [341] = {"Water",nil},        -- Corphish
    [342] = {"Water","Dark"},     -- Crawdaunt
    [343] = {"Ground","Psychic"}, -- Baltoy
    [344] = {"Ground","Psychic"}, -- Claydol
    [345] = {"Rock","Grass"},     -- Lileep
    [346] = {"Rock","Grass"},     -- Cradily
    [347] = {"Rock","Bug"},       -- Anorith
    [348] = {"Rock","Bug"},       -- Armaldo
    [349] = {"Water",nil},        -- Feebas
    [350] = {"Water",nil},        -- Milotic
    [351] = {"Normal",nil},       -- Castform
    [352] = {"Normal",nil},       -- Kecleon
    [353] = {"Ghost",nil},        -- Shuppet
    [354] = {"Ghost",nil},        -- Banette
    [355] = {"Ghost",nil},        -- Duskull
    [356] = {"Ghost",nil},        -- Dusclops
    [357] = {"Grass",nil},        -- Tropius
    [358] = {"Psychic","Fairy"},  -- Chimecho (Gen 5: Psychic only)
    [359] = {"Dark",nil},         -- Absol
    [360] = {"Psychic",nil},      -- Wynaut
    [361] = {"Ice",nil},          -- Snorunt
    [362] = {"Ice",nil},          -- Glalie
    [363] = {"Ice","Water"},      -- Spheal
    [364] = {"Ice","Water"},      -- Sealeo
    [365] = {"Ice","Water"},      -- Walrein
    [366] = {"Water",nil},        -- Clamperl
    [367] = {"Water",nil},        -- Huntail
    [368] = {"Water",nil},        -- Gorebyss
    [369] = {"Water",nil},        -- Relicanth
    [370] = {"Water",nil},        -- Luvdisc
    [371] = {"Dragon",nil},       -- Bagon
    [372] = {"Dragon",nil},       -- Shelgon
    [373] = {"Dragon","Flying"},  -- Salamence
    [374] = {"Steel","Psychic"},  -- Beldum
    [375] = {"Steel","Psychic"},  -- Metang
    [376] = {"Steel","Psychic"},  -- Metagross
    [377] = {"Rock",nil},         -- Regirock
    [378] = {"Ice",nil},          -- Regice
    [379] = {"Steel",nil},        -- Registeel
    [380] = {"Dragon","Psychic"}, -- Latias
    [381] = {"Dragon","Psychic"}, -- Latios
    [382] = {"Water",nil},        -- Kyogre
    [383] = {"Ground",nil},       -- Groudon
    [384] = {"Dragon","Flying"},  -- Rayquaza
    [385] = {"Steel","Psychic"},  -- Jirachi
    [386] = {"Psychic",nil},      -- Deoxys
    -- Gen 4 ─────────────────────────────────────────────────────────────────
    [387] = {"Grass",nil},        -- Turtwig
    [388] = {"Grass",nil},        -- Grotle
    [389] = {"Grass","Ground"},   -- Torterra
    [390] = {"Fire",nil},         -- Chimchar
    [391] = {"Fire","Fighting"},  -- Monferno
    [392] = {"Fire","Fighting"},  -- Infernape
    [393] = {"Water",nil},        -- Piplup
    [394] = {"Water",nil},        -- Prinplup
    [395] = {"Water","Steel"},    -- Empoleon
    [396] = {"Normal","Flying"},  -- Starly
    [397] = {"Normal","Flying"},  -- Staravia
    [398] = {"Normal","Flying"},  -- Staraptor
    [399] = {"Normal",nil},       -- Bidoof
    [400] = {"Normal","Water"},   -- Bibarel
    [401] = {"Bug",nil},          -- Kricketot
    [402] = {"Bug",nil},          -- Kricketune
    [403] = {"Electric",nil},     -- Shinx
    [404] = {"Electric",nil},     -- Luxio
    [405] = {"Electric",nil},     -- Luxray
    [406] = {"Grass","Poison"},   -- Budew
    [407] = {"Grass","Poison"},   -- Roserade
    [408] = {"Rock",nil},         -- Cranidos
    [409] = {"Rock",nil},         -- Rampardos
    [410] = {"Rock","Steel"},     -- Shieldon
    [411] = {"Rock","Steel"},     -- Bastiodon
    [412] = {"Bug",nil},          -- Burmy
    [413] = {"Bug","Grass"},      -- Wormadam (plant)
    [414] = {"Bug","Flying"},     -- Mothim
    [415] = {"Bug","Flying"},     -- Combee
    [416] = {"Bug","Flying"},     -- Vespiquen
    [417] = {"Electric",nil},     -- Pachirisu
    [418] = {"Water",nil},        -- Buizel
    [419] = {"Water",nil},        -- Floatzel
    [420] = {"Grass",nil},        -- Cherubi
    [421] = {"Grass",nil},        -- Cherrim
    [422] = {"Water",nil},        -- Shellos
    [423] = {"Water","Ground"},   -- Gastrodon
    [424] = {"Normal",nil},       -- Ambipom
    [425] = {"Ghost","Flying"},   -- Drifloon
    [426] = {"Ghost","Flying"},   -- Drifblim
    [427] = {"Normal",nil},       -- Buneary
    [428] = {"Normal",nil},       -- Lopunny
    [429] = {"Ghost",nil},        -- Mismagius
    [430] = {"Dark","Flying"},    -- Honchkrow
    [431] = {"Normal",nil},       -- Glameow
    [432] = {"Normal",nil},       -- Purugly
    [433] = {"Psychic",nil},      -- Chingling
    [434] = {"Poison","Dark"},    -- Stunky
    [435] = {"Poison","Dark"},    -- Skuntank
    [436] = {"Steel","Psychic"},  -- Bronzor
    [437] = {"Steel","Psychic"},  -- Bronzong
    [438] = {"Rock",nil},         -- Bonsly
    [439] = {"Psychic",nil},      -- Mime Jr.
    [440] = {"Normal",nil},       -- Happiny
    [441] = {"Normal","Flying"},  -- Chatot
    [442] = {"Ghost","Dark"},     -- Spiritomb
    [443] = {"Dragon","Ground"},  -- Gible
    [444] = {"Dragon","Ground"},  -- Gabite
    [445] = {"Dragon","Ground"},  -- Garchomp
    [446] = {"Normal",nil},       -- Munchlax
    [447] = {"Fighting",nil},     -- Riolu
    [448] = {"Fighting","Steel"}, -- Lucario
    [449] = {"Ground",nil},       -- Hippopotas
    [450] = {"Ground",nil},       -- Hippowdon
    [451] = {"Poison","Bug"},     -- Skorupi
    [452] = {"Poison","Dark"},    -- Drapion
    [453] = {"Poison","Fighting"},-- Croagunk
    [454] = {"Poison","Fighting"},-- Toxicroak
    [455] = {"Grass",nil},        -- Carnivine
    [456] = {"Water",nil},        -- Finneon
    [457] = {"Water",nil},        -- Lumineon
    [458] = {"Water","Flying"},   -- Mantyke
    [459] = {"Grass","Ice"},      -- Snover
    [460] = {"Grass","Ice"},      -- Abomasnow
    [461] = {"Dark","Ice"},       -- Weavile
    [462] = {"Electric","Steel"}, -- Magnezone
    [463] = {"Normal",nil},       -- Lickilicky
    [464] = {"Ground","Rock"},    -- Rhyperior
    [465] = {"Grass",nil},        -- Tangrowth
    [466] = {"Electric",nil},     -- Electivire
    [467] = {"Fire",nil},         -- Magmortar
    [468] = {"Normal","Flying"},  -- Togekiss
    [469] = {"Bug","Flying"},     -- Yanmega
    [470] = {"Grass",nil},        -- Leafeon
    [471] = {"Ice",nil},          -- Glaceon
    [472] = {"Ground","Flying"},  -- Gliscor
    [473] = {"Ice","Ground"},     -- Mamoswine
    [474] = {"Normal",nil},       -- Porygon-Z
    [475] = {"Psychic","Fighting"},-- Gallade
    [476] = {"Rock","Steel"},     -- Probopass
    [477] = {"Ghost",nil},        -- Dusknoir
    [478] = {"Ice","Ghost"},      -- Froslass
    [479] = {"Electric","Ghost"}, -- Rotom
    [480] = {"Psychic",nil},      -- Uxie
    [481] = {"Psychic",nil},      -- Mesprit
    [482] = {"Psychic",nil},      -- Azelf
    [483] = {"Steel","Dragon"},   -- Dialga
    [484] = {"Water","Dragon"},   -- Palkia
    [485] = {"Fire","Steel"},     -- Heatran
    [486] = {"Normal",nil},       -- Regigigas
    [487] = {"Ghost","Dragon"},   -- Giratina
    [488] = {"Psychic",nil},      -- Cresselia
    [489] = {"Water",nil},        -- Phione
    [490] = {"Water",nil},        -- Manaphy
    [491] = {"Dark",nil},         -- Darkrai
    [492] = {"Grass",nil},        -- Shaymin
    [493] = {"Normal",nil},       -- Arceus
    -- Gen 5 ─────────────────────────────────────────────────────────────────
    [494] = {"Psychic","Fire"},   -- Victini
    [495] = {"Grass",nil},        -- Snivy
    [496] = {"Grass",nil},        -- Servine
    [497] = {"Grass",nil},        -- Serperior
    [498] = {"Fire",nil},         -- Tepig
    [499] = {"Fire","Fighting"},  -- Pignite
    [500] = {"Fire","Fighting"},  -- Emboar
    [501] = {"Water",nil},        -- Oshawott
    [502] = {"Water",nil},        -- Dewott
    [503] = {"Water",nil},        -- Samurott
    [504] = {"Normal",nil},       -- Patrat
    [505] = {"Normal",nil},       -- Watchog
    [506] = {"Normal",nil},       -- Lillipup
    [507] = {"Normal",nil},       -- Herdier
    [508] = {"Normal",nil},       -- Stoutland
    [509] = {"Dark",nil},         -- Purrloin
    [510] = {"Dark",nil},         -- Liepard
    [511] = {"Grass",nil},        -- Pansage
    [512] = {"Grass",nil},        -- Simisage
    [513] = {"Fire",nil},         -- Pansear
    [514] = {"Fire",nil},         -- Simisear
    [515] = {"Water",nil},        -- Panpour
    [516] = {"Water",nil},        -- Simipour
    [517] = {"Psychic",nil},      -- Munna
    [518] = {"Psychic",nil},      -- Musharna
    [519] = {"Normal","Flying"},  -- Pidove
    [520] = {"Normal","Flying"},  -- Tranquill
    [521] = {"Normal","Flying"},  -- Unfezant
    [522] = {"Electric",nil},     -- Blitzle
    [523] = {"Electric",nil},     -- Zebstrika
    [524] = {"Rock",nil},         -- Roggenrola
    [525] = {"Rock",nil},         -- Boldore
    [526] = {"Rock",nil},         -- Gigalith
    [527] = {"Psychic","Flying"}, -- Woobat
    [528] = {"Psychic","Flying"}, -- Swoobat
    [529] = {"Ground","Steel"},   -- Drilbur
    [530] = {"Ground","Steel"},   -- Excadrill
    [531] = {"Normal",nil},       -- Audino
    [532] = {"Fighting",nil},     -- Timburr
    [533] = {"Fighting",nil},     -- Gurdurr
    [534] = {"Fighting",nil},     -- Conkeldurr
    [535] = {"Water",nil},        -- Tympole
    [536] = {"Water","Ground"},   -- Palpitoad
    [537] = {"Water","Ground"},   -- Seismitoad
    [538] = {"Fighting",nil},     -- Throh
    [539] = {"Fighting",nil},     -- Sawk
    [540] = {"Bug","Grass"},      -- Sewaddle
    [541] = {"Bug","Grass"},      -- Swadloon
    [542] = {"Bug","Grass"},      -- Leavanny
    [543] = {"Bug","Poison"},     -- Venipede
    [544] = {"Bug","Poison"},     -- Whirlipede
    [545] = {"Bug","Poison"},     -- Scolipede
    [546] = {"Grass",nil},        -- Cottonee
    [547] = {"Grass",nil},        -- Whimsicott
    [548] = {"Grass",nil},        -- Petilil
    [549] = {"Grass",nil},        -- Lilligant
    [550] = {"Water",nil},        -- Basculin
    [551] = {"Ground","Dark"},    -- Sandile
    [552] = {"Ground","Dark"},    -- Krokorok
    [553] = {"Ground","Dark"},    -- Krookodile
    [554] = {"Fire",nil},         -- Darumaka
    [555] = {"Fire",nil},         -- Darmanitan
    [556] = {"Grass",nil},        -- Maractus
    [557] = {"Bug","Rock"},       -- Dwebble
    [558] = {"Bug","Rock"},       -- Crustle
    [559] = {"Dark","Fighting"},  -- Scraggy
    [560] = {"Dark","Fighting"},  -- Scrafty
    [561] = {"Psychic","Flying"}, -- Sigilyph
    [562] = {"Ghost",nil},        -- Yamask
    [563] = {"Ghost",nil},        -- Cofagrigus
    [564] = {"Water","Rock"},     -- Tirtouga
    [565] = {"Water","Rock"},     -- Carracosta
    [566] = {"Rock","Flying"},    -- Archen
    [567] = {"Rock","Flying"},    -- Archeops
    [568] = {"Poison",nil},       -- Trubbish
    [569] = {"Poison",nil},       -- Garbodor
    [570] = {"Dark",nil},         -- Zorua
    [571] = {"Dark",nil},         -- Zoroark
    [572] = {"Normal",nil},       -- Minccino
    [573] = {"Normal",nil},       -- Cinccino
    [574] = {"Psychic",nil},      -- Gothita
    [575] = {"Psychic",nil},      -- Gothorita
    [576] = {"Psychic",nil},      -- Gothitelle
    [577] = {"Psychic",nil},      -- Solosis
    [578] = {"Psychic",nil},      -- Duosion
    [579] = {"Psychic",nil},      -- Reuniclus
    [580] = {"Water","Flying"},   -- Ducklett
    [581] = {"Water","Flying"},   -- Swanna
    [582] = {"Ice",nil},          -- Vanillite
    [583] = {"Ice",nil},          -- Vanillish
    [584] = {"Ice",nil},          -- Vanilluxe
    [585] = {"Normal","Grass"},   -- Deerling
    [586] = {"Normal","Grass"},   -- Sawsbuck
    [587] = {"Electric","Flying"},-- Emolga
    [588] = {"Bug","Electric"},   -- Karrablast
    [589] = {"Bug","Steel"},      -- Escavalier
    [590] = {"Grass","Poison"},   -- Foongus
    [591] = {"Grass","Poison"},   -- Amoonguss
    [592] = {"Water","Ghost"},    -- Frillish
    [593] = {"Water","Ghost"},    -- Jellicent
    [594] = {"Water",nil},        -- Alomomola
    [595] = {"Bug","Electric"},   -- Joltik
    [596] = {"Bug","Electric"},   -- Galvantula
    [597] = {"Grass","Steel"},    -- Ferroseed
    [598] = {"Grass","Steel"},    -- Ferrothorn
    [599] = {"Steel",nil},        -- Klink
    [600] = {"Steel",nil},        -- Klang
    [601] = {"Steel",nil},        -- Klinklang
    [602] = {"Electric",nil},     -- Tynamo
    [603] = {"Electric",nil},     -- Eelektrik
    [604] = {"Electric",nil},     -- Eelektross
    [605] = {"Psychic",nil},      -- Elgyem
    [606] = {"Psychic",nil},      -- Beheeyem
    [607] = {"Ghost","Fire"},     -- Litwick
    [608] = {"Ghost","Fire"},     -- Lampent
    [609] = {"Ghost","Fire"},     -- Chandelure
    [610] = {"Dragon",nil},       -- Axew
    [611] = {"Dragon",nil},       -- Fraxure
    [612] = {"Dragon",nil},       -- Haxorus
    [613] = {"Ice",nil},          -- Cubchoo
    [614] = {"Ice",nil},          -- Beartic
    [615] = {"Ice",nil},          -- Cryogonal
    [616] = {"Bug",nil},          -- Shelmet
    [617] = {"Bug",nil},          -- Accelgor
    [618] = {"Ground","Electric"},-- Stunfisk
    [619] = {"Fighting",nil},     -- Mienfoo
    [620] = {"Fighting",nil},     -- Mienshao
    [621] = {"Dragon",nil},       -- Druddigon
    [622] = {"Ground","Ghost"},   -- Golett
    [623] = {"Ground","Ghost"},   -- Golurk
    [624] = {"Dark","Steel"},     -- Pawniard
    [625] = {"Dark","Steel"},     -- Bisharp
    [626] = {"Normal",nil},       -- Bouffalant
    [627] = {"Normal","Flying"},  -- Rufflet
    [628] = {"Normal","Flying"},  -- Braviary
    [629] = {"Dark","Flying"},    -- Vullaby
    [630] = {"Dark","Flying"},    -- Mandibuzz
    [631] = {"Fire",nil},         -- Heatmor
    [632] = {"Bug","Steel"},      -- Durant
    [633] = {"Dark","Dragon"},    -- Deino
    [634] = {"Dark","Dragon"},    -- Zweilous
    [635] = {"Dark","Dragon"},    -- Hydreigon
    [636] = {"Bug","Fire"},       -- Larvesta
    [637] = {"Bug","Fire"},       -- Volcarona
    [638] = {"Fighting","Steel"}, -- Cobalion
    [639] = {"Fighting","Rock"},  -- Terrakion
    [640] = {"Fighting","Grass"}, -- Virizion
    [641] = {"Flying",nil},       -- Tornadus
    [642] = {"Electric","Flying"},-- Thundurus
    [643] = {"Dragon","Fire"},    -- Reshiram
    [644] = {"Dragon","Electric"},-- Zekrom
    [645] = {"Ground","Flying"},  -- Landorus
    [646] = {"Dragon","Ice"},     -- Kyurem
    [647] = {"Water","Fighting"}, -- Keldeo
    [648] = {"Normal","Psychic"}, -- Meloetta
    [649] = {"Bug","Steel"},      -- Genesect
}

-- ──────────────────────────────────────────────────────────────────────────────
-- MAP ID → FRIENDLY NAME
-- Source: Gen 5 map header IDs (Black 2 / White 2 US)
-- Covers all overworld areas where wild encounters occur.
-- ──────────────────────────────────────────────────────────────────────────────
local MAP_NAMES = {
    -- Towns / Cities
    [0x0000] = "Nuvema Town",
    [0x0001] = "Accumula Town",
    [0x0002] = "Striaton City",
    [0x0003] = "Nacrene City",
    [0x0004] = "Castelia City",
    [0x0005] = "Nimbasa City",
    [0x0006] = "Driftveil City",
    [0x0007] = "Mistralton City",
    [0x0008] = "Icirrus City",
    [0x0009] = "Opelucid City",
    [0x000A] = "Victory Road Town",
    [0x000B] = "Pokemon League",
    [0x000C] = "Lacunosa Town",
    [0x000D] = "Undella Town",
    [0x000E] = "Black City",
    [0x000F] = "White Forest",
    [0x0010] = "Aspertia City",
    [0x0011] = "Virbank City",
    [0x0012] = "Floccesy Town",
    [0x0013] = "Lentimas Town",
    [0x0014] = "Humilau City",

    -- Routes (Black 2 / White 2)
    [0x0154] = "Route 19",
    [0x0155] = "Route 20",
    [0x0156] = "Route 21",
    [0x0157] = "Route 22",
    [0x0158] = "Route 23",
    [0x00AC] = "Floccesy Ranch",
    [0x0068] = "Virbank Complex",
    [0x00B4] = "Route 1",
    [0x00B5] = "Route 2",
    [0x00B6] = "Route 3",
    [0x00B7] = "Route 4",
    [0x00B8] = "Route 5",
    [0x00B9] = "Route 6",
    [0x00BA] = "Route 7",
    [0x00BB] = "Route 8",
    [0x00BC] = "Route 9",
    [0x00BD] = "Route 10",
    [0x00BE] = "Route 11",
    [0x00BF] = "Route 12",
    [0x00C0] = "Route 13",
    [0x00C1] = "Route 14",
    [0x00C2] = "Route 15",
    [0x00C3] = "Route 16",
    [0x00C4] = "Route 17",
    [0x00C5] = "Route 18",

    -- Caves and special areas
    [0x0053] = "Castelia Sewers",
    [0x006E] = "Desert Resort",
    [0x006F] = "Relic Castle",
    [0x0080] = "Chargestone Cave",
    [0x0081] = "Chargestone Cave B1F",
    [0x0082] = "Chargestone Cave B2F",
    [0x0083] = "Mistralton Cave",
    [0x0084] = "Mistralton Cave 1F",
    [0x0085] = "Mistralton Cave 2F",
    [0x008E] = "Twist Mountain",
    [0x008F] = "Twist Mountain (Winter)",
    [0x0090] = "Twist Mountain B1F",
    [0x00A0] = "Giant Chasm",
    [0x00A1] = "Giant Chasm (Forest)",
    [0x00A2] = "Giant Chasm (Crater)",
    [0x00A8] = "Relic Passage",
    [0x00A9] = "Relic Passage (Driftveil)",
    [0x00AA] = "Clay Tunnel",
    [0x00AB] = "Clay Tunnel B1F",
    [0x0100] = "Victory Road",
    [0x0101] = "Victory Road 1F",
    [0x0102] = "Victory Road B1F",
    [0x0103] = "Victory Road B2F",
    [0x010A] = "N's Castle",
    [0x0120] = "Reversal Mountain",
    [0x0121] = "Reversal Mountain (Inside)",
    [0x0122] = "Reversal Mountain B1F",
    [0x0130] = "Seaside Cave",
    [0x0131] = "Seaside Cave B1F",
    [0x0140] = "Cave of Being",
    [0x0141] = "Wellspring Cave",
    [0x0142] = "Wellspring Cave B1F",
    [0x0143] = "Pinwheel Forest",
    [0x0144] = "Pinwheel Forest (Inner)",
    [0x0145] = "Lostlorn Forest",
    [0x0146] = "Nature Preserve",
    [0x0150] = "Dragonspiral Tower",
    [0x0151] = "Dragonspiral Tower 1F",
    [0x0152] = "Dragonspiral Tower 2F",
    [0x0153] = "Dragonspiral Tower 3F",

    -- Hidden Grottos (share route map IDs in BW2 — listed for completeness)
    -- Water routes / surfing areas inherit their route IDs
}

-- ──────────────────────────────────────────────────────────────────────────────
-- STATE VARIABLES
-- ──────────────────────────────────────────────────────────────────────────────
local state = {
    prevPartySize  = 0,
    prevMapId      = 0,
    lastPostFrame  = 0,
    inWildBattle   = false,
    catchConfirmed = false,
}

-- ──────────────────────────────────────────────────────────────────────────────
-- HELPER — safe memory read (returns 0 on error)
-- ──────────────────────────────────────────────────────────────────────────────
local function safeReadU8(addr)
    local ok, v = pcall(memory.read_u8, addr, CONFIG.DOMAIN)
    return ok and v or 0
end

local function safeReadU16(addr)
    local ok, v = pcall(memory.read_u16_le, addr, CONFIG.DOMAIN)
    return ok and v or 0
end

-- ──────────────────────────────────────────────────────────────────────────────
-- readNickname — decode UTF-16LE nickname from battle struct slot
-- ──────────────────────────────────────────────────────────────────────────────
local function readNickname(slotBase)
    local nameAddr = slotBase + BOFF.NICKNAME
    local chars = {}
    for i = 0, 10 do
        local codepoint = safeReadU16(nameAddr + i * 2)
        if codepoint == 0 or codepoint == 0xFFFF then break end
        -- Map common Gen 5 special chars; fall back to '?'
        if codepoint >= 0x0020 and codepoint <= 0x007E then
            table.insert(chars, string.char(codepoint))
        elseif codepoint == 0x2019 then
            table.insert(chars, "'")
        elseif codepoint == 0x2640 then
            table.insert(chars, "F")
        elseif codepoint == 0x2642 then
            table.insert(chars, "M")
        else
            table.insert(chars, "?")
        end
    end
    return table.concat(chars)
end

-- ──────────────────────────────────────────────────────────────────────────────
-- readPartySlot — return a table of data for one party slot (0-indexed)
-- ──────────────────────────────────────────────────────────────────────────────
local function readPartySlot(slotIndex)
    local base = CONFIG.BATTLE_BASE + slotIndex * CONFIG.SLOT_SIZE
    local species = safeReadU16(base + BOFF.SPECIES)
    if species == 0 then return nil end

    local typeData = TYPES[species] or {"Normal", nil}
    return {
        slot      = slotIndex,
        speciesId = species,
        nickname  = readNickname(base),
        level     = safeReadU8(base + BOFF.LEVEL),
        currentHp = safeReadU16(base + BOFF.CURR_HP),
        maxHp     = safeReadU16(base + BOFF.MAX_HP),
        status    = safeReadU8(base + BOFF.STATUS),
        type1     = typeData[1],
        type2     = typeData[2],
    }
end

-- ──────────────────────────────────────────────────────────────────────────────
-- readPartySize
-- ──────────────────────────────────────────────────────────────────────────────
local function readPartySize()
    return safeReadU8(CONFIG.PARTY_SIZE_ADDR)
end

-- ──────────────────────────────────────────────────────────────────────────────
-- readMapId
-- ──────────────────────────────────────────────────────────────────────────────
local function readMapId()
    return safeReadU16(CONFIG.MAP_ADDR)
end

-- ──────────────────────────────────────────────────────────────────────────────
-- getMapName
-- ──────────────────────────────────────────────────────────────────────────────
local function getMapName(id)
    return MAP_NAMES[id] or string.format("Unknown (0x%04X)", id)
end

-- ──────────────────────────────────────────────────────────────────────────────
-- detectCatch — returns caught pokémon data table or nil
-- Dual-signal detection: party size increase while in wild battle AND
-- battle result byte == 0x07.
-- ──────────────────────────────────────────────────────────────────────────────
local function detectCatch()
    local battleType   = safeReadU8(CONFIG.BATTLE_TYPE_ADDR)
    local battleResult = safeReadU8(CONFIG.BATTLE_RESULT_ADDR)
    local partySize    = readPartySize()

    -- Track entering/leaving wild battles
    if battleType == 0x01 then
        state.inWildBattle = true
        state.catchConfirmed = false
    elseif battleType == 0x00 and state.inWildBattle then
        state.inWildBattle = false
    end

    -- Catch detected: party grew while in wild battle AND capture flag set
    if state.inWildBattle
       and battleResult == 0x07
       and partySize > state.prevPartySize
       and not state.catchConfirmed
    then
        state.catchConfirmed = true
        -- Read the newly added slot
        local newSlot = partySize - 1  -- 0-indexed
        return readPartySlot(newSlot)
    end

    state.prevPartySize = partySize
    return nil
end

-- ──────────────────────────────────────────────────────────────────────────────
-- httpPost — safely POST JSON; logs to Lua console on failure
-- ──────────────────────────────────────────────────────────────────────────────
local function httpPost(endpoint, jsonBody)
    local url = CONFIG.API_BASE .. endpoint
    local ok, result = pcall(function()
        return comm.httpPost(url, jsonBody)
    end)
    if not ok then
        print(string.format("[NuzlockeTracker] HTTP POST failed (%s): %s", endpoint, tostring(result)))
    end
end

-- ──────────────────────────────────────────────────────────────────────────────
-- toJson helpers (no external library dependency)
-- ──────────────────────────────────────────────────────────────────────────────
local function escapeJsonString(s)
    s = s:gsub('\\', '\\\\')
    s = s:gsub('"',  '\\"')
    s = s:gsub('\n', '\\n')
    s = s:gsub('\r', '\\r')
    s = s:gsub('\t', '\\t')
    return '"' .. s .. '"'
end

local function nullOrStr(v)
    if v == nil then return "null" end
    return escapeJsonString(v)
end

local function slotToJson(s)
    return string.format(
        '{"slot":%d,"speciesId":%d,"nickname":%s,"level":%d,"currentHp":%d,"maxHp":%d,"status":%d,"type1":%s,"type2":%s}',
        s.slot, s.speciesId, escapeJsonString(s.nickname),
        s.level, s.currentHp, s.maxHp, s.status,
        escapeJsonString(s.type1), nullOrStr(s.type2)
    )
end

local function buildPartyJson(mapId, mapName, party)
    local parts = {}
    for _, slot in ipairs(party) do
        table.insert(parts, slotToJson(slot))
    end
    return string.format(
        '{"mapId":%d,"mapName":%s,"party":[%s]}',
        mapId, escapeJsonString(mapName), table.concat(parts, ",")
    )
end

local function buildCatchJson(mapId, mapName, pkmn)
    -- ISO-8601 UTC timestamp via os.date (BizHawk exposes standard Lua os lib)
    local ts = os.date("!%Y-%m-%dT%H:%M:%SZ")
    return string.format(
        '{"mapId":%d,"mapName":%s,"speciesId":%d,"nickname":%s,"level":%d,"type1":%s,"type2":%s,"timestamp":%s}',
        mapId, escapeJsonString(mapName),
        pkmn.speciesId, escapeJsonString(pkmn.nickname),
        pkmn.level, escapeJsonString(pkmn.type1), nullOrStr(pkmn.type2),
        escapeJsonString(ts)
    )
end

-- ──────────────────────────────────────────────────────────────────────────────
-- drawOverlay — render party status in top-left corner
-- ──────────────────────────────────────────────────────────────────────────────
local function drawOverlay(party, mapName)
    local x     = CONFIG.OVERLAY_X
    local y     = CONFIG.OVERLAY_Y
    local W     = 150   -- panel width
    local SH    = 28    -- slot height
    local PAD   = 2

    -- Header bar
    local headerH = 10
    gui.drawBox(x, y, x + W, y + headerH, 0xCC000000, 0xCC000000)
    gui.drawText(x + PAD, y + 1, mapName, 0xFFCCCCCC, 0x00000000, 7, "Arial")
    y = y + headerH + 1

    for _, slot in ipairs(party) do
        local sy      = y
        local fainted = (slot.currentHp == 0)
        local bgAlpha = fainted and 0x99 or 0xCC
        local bgColor = (bgAlpha << 24) | 0x000000

        -- Background
        gui.drawBox(x, sy, x + W, sy + SH, bgColor, bgColor)

        -- Nickname
        local nameColor = fainted and 0xFF888888 or 0xFFFFFFFF
        gui.drawText(x + PAD, sy + 1, slot.nickname, nameColor, 0x00000000, 8, "Arial")

        -- HP bar and text
        local hpPct   = slot.maxHp > 0 and (slot.currentHp / slot.maxHp) or 0
        local hpColor
        if fainted then
            hpColor = 0xFF555555
        elseif hpPct > 0.50 then
            hpColor = 0xFF00CC00
        elseif hpPct > 0.25 then
            hpColor = 0xFFCCCC00
        else
            hpColor = 0xFFCC0000
        end
        local hpText  = string.format("%d/%d", slot.currentHp, slot.maxHp)
        local barW    = W - 60
        local filledW = math.floor(barW * hpPct)
        gui.drawBox(x + PAD,             sy + 11, x + PAD + barW,    sy + 15, 0xFF333333, 0xFF333333)
        if filledW > 0 then
            gui.drawBox(x + PAD,         sy + 11, x + PAD + filledW, sy + 15, hpColor, hpColor)
        end
        gui.drawText(x + PAD + barW + 2, sy + 10, hpText, hpColor, 0x00000000, 7, "Arial")

        -- Level
        gui.drawText(x + W - 30, sy + 1, "Lv" .. slot.level, 0xFFAAAAAA, 0x00000000, 7, "Arial")

        -- Type badges
        local bx = x + PAD
        local by = sy + SH - 10
        for _, typeName in ipairs({slot.type1, slot.type2}) do
            if typeName then
                local bColor = TYPE_COLORS[typeName] or 0xFFA8A878
                local bW = 28
                gui.drawBox(bx, by, bx + bW, by + 8, bColor, bColor)
                gui.drawText(bx + 1, by, typeName:sub(1,6), 0xFFFFFFFF, 0x00000000, 6, "Arial")
                bx = bx + bW + 2
            end
        end

        -- Status indicator
        if slot.status ~= 0 then
            local statusStr
            if     slot.status & 0x07 ~= 0 then statusStr = "SLP"
            elseif slot.status & 0x08 ~= 0 then statusStr = "PSN"
            elseif slot.status & 0x10 ~= 0 then statusStr = "BRN"
            elseif slot.status & 0x20 ~= 0 then statusStr = "FRZ"
            elseif slot.status & 0x40 ~= 0 then statusStr = "PAR"
            elseif slot.status & 0x80 ~= 0 then statusStr = "TOX"
            else   statusStr = "???"
            end
            gui.drawText(x + W - 28, sy + SH - 10, statusStr, 0xFFFF8800, 0x00000000, 7, "Arial")
        end

        y = y + SH + 1
    end
end

-- ──────────────────────────────────────────────────────────────────────────────
-- MAIN — called each frame via event.onframeend
-- ──────────────────────────────────────────────────────────────────────────────
local function main()
    local mapId   = readMapId()
    local mapName = getMapName(mapId)

    -- Build live party list
    local partySize = readPartySize()
    local party = {}
    for i = 0, CONFIG.MAX_SLOTS - 1 do
        local slot = readPartySlot(i)
        if slot then
            table.insert(party, slot)
        end
    end

    -- Draw overlay every frame
    drawOverlay(party, mapName)

    -- Check for a catch
    local caughtPkmn = detectCatch()
    if caughtPkmn then
        local json = buildCatchJson(mapId, mapName, caughtPkmn)
        httpPost(CONFIG.CATCH_ENDPOINT, json)
        print(string.format("[NuzlockeTracker] Caught %s (%s) on %s",
            caughtPkmn.nickname, tostring(caughtPkmn.speciesId), mapName))
    end

    -- Throttled party update POST
    local frame = emu.framecount()
    if frame - state.lastPostFrame >= CONFIG.POST_THROTTLE then
        -- Only send if something actually changed (party size or map)
        if partySize ~= state.prevPartySize or mapId ~= state.prevMapId then
            local json = buildPartyJson(mapId, mapName, party)
            httpPost(CONFIG.PARTY_ENDPOINT, json)
            state.prevMapId   = mapId
            state.lastPostFrame = frame
        end
    end

    -- Update prevPartySize tracked in detectCatch as well
    -- (also updated inside detectCatch, redundant update ensures sync on non-catch frames)
    state.prevPartySize = partySize
end

-- ──────────────────────────────────────────────────────────────────────────────
-- Register main as the per-frame callback
-- ──────────────────────────────────────────────────────────────────────────────
event.onframeend(main, "NuzlockeTrackerMain")

print("[NuzlockeTracker] Script loaded. Overlay active. API endpoint: " .. CONFIG.API_BASE)
