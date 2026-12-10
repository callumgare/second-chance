//
//  GameInfoProvider+Bundles.swift
//  GameCatalog
//
//  Generated from the program bundles in Bundles/ by `sc generate`.
//  Don't edit it: change the bundles and run that again. A test fails
//  when this file isn't what the bundles make.

nonisolated extension GameInfoProvider {
    /// Every game a bundle describes, in the order lists show them.
    static let bundledGames: [GameInfo] = [
        GameInfo(
            id: "supaplex",
            title: "Supaplex",
            diskCount: 1,
            gameEngine: .dosbox,
            internalGameExePath: "/SUPAPLEX/PLAY.BAT",
            program: "digital-integration/supaplex",
            displayName: "Supaplex"
        ),
        GameInfo(
            id: "neverhood",
            title: "The Neverhood",
            diskCount: 1,
            gameEngine: .scummvm,
            detectionAliases: ["NEVERHOOD"],
            program: "dreamworks-interactive/neverhood",
            displayName: "The Neverhood"
        ),
        GameInfo(
            id: "icy-tower",
            title: "Icy Tower",
            diskCount: 1,
            graphics: .directDraw,
            internalGameExePath: "/IcyTower/icytower13.exe",
            program: "freeware/icy-tower",
            displayName: "Icy Tower"
        ),
        GameInfo(
            id: "iji",
            title: "Iji",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Iji/iji.exe",
            program: "freeware/iji",
            displayName: "Iji"
        ),
        GameInfo(
            id: "laser-tank",
            title: "LaserTank",
            diskCount: 1,
            internalGameExePath: "/LaserTank/lasertank.exe",
            program: "freeware/laser-tank",
            displayName: "LaserTank"
        ),
        GameInfo(
            id: "lure-of-the-temptress",
            title: "Lure of the Temptress",
            diskCount: 1,
            gameEngine: .scummvm,
            program: "freeware/lure-of-the-temptress",
            displayName: "Lure of the Temptress"
        ),
        GameInfo(
            id: "skifree",
            title: "SkiFree",
            diskCount: 1,
            internalGameExePath: "/SkiFree/ski32.exe",
            program: "freeware/skifree",
            displayName: "SkiFree"
        ),
        GameInfo(
            id: "tyrian-2000",
            title: "Tyrian 2000",
            diskCount: 1,
            gameEngine: .dosbox,
            internalGameExePath: "/TYRIAN/TYRIAN2K.EXE",
            program: "freeware/tyrian-2000",
            displayName: "Tyrian 2000"
        ),
        GameInfo(
            id: "ingenious",
            title: "Ingenious!",
            diskCount: 1,
            gameEngine: .basilisk,
            detectionAliases: ["Ingenious CD"],
            program: "ingenious-consortium/ingenious",
            displayName: "Ingenious"
        ),
        GameInfo(
            id: "gizmos-and-gadgets",
            title: "Super Solvers: Gizmos & Gadgets!",
            diskCount: 1,
            internalGameExePath: "/TLC/GIZMOS/SSGWIN32.EXE",
            detectionAliases: ["SSGCD"],
            program: "learning-company/gizmos-and-gadgets",
            displayName: "Gizmos & Gadgets!"
        ),
        GameInfo(
            id: "simant",
            title: "SimAnt: The Electronic Ant Colony",
            diskCount: 1,
            gameEngine: .dosbox,
            internalGameExePath: "/SIMANT/SIMANT.EXE",
            program: "maxis/simant",
            displayName: "SimAnt"
        ),
        GameInfo(
            id: "mindmaze",
            title: "MindMaze",
            diskCount: 1,
            internalGameExePath: "/Program Files/Microsoft Reference/Encarta 97/ENC97.EXE",
            program: "microsoft/mindmaze",
            displayName: "MindMaze"
        ),
        GameInfo(
            id: "key-fairy",
            title: "Key Fairy",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Key Fairy/Key Fairy/Key Fairy.exe",
            steam: .init(appID: 2878580, installDir: "Key Fairy", exe: "Key Fairy.exe"),
            program: "owl-machine/key-fairy",
            displayName: "Key Fairy"
        ),
        GameInfo(
            id: "key-fairy-demo",
            title: "Key Fairy Demo",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Key Fairy Demo/Key Fairy/Key Fairy.exe",
            steam: .init(appID: 3539800, installDir: "Key Fairy Demo", exe: "Key Fairy.exe"),
            program: "owl-machine/key-fairy-demo",
            displayName: "Key Fairy Demo"
        ),
        GameInfo(
            id: "lemmings",
            title: "Lemmings",
            diskCount: 1,
            gameEngine: .dosbox,
            internalGameExePath: "/LEMMINGS/START.BAT",
            program: "psygnosis/lemmings",
            displayName: "Lemmings"
        ),
        GameInfo(
            id: "i-spy-spooky-mansion",
            title: "I SPY Spooky Mansion",
            diskCount: 1,
            internalGameExePath: "/Program Files (x86)/Scholastic/I SPY Spooky Mansion/_Spooky.exe",
            program: "scholastic/i-spy-spooky-mansion",
            displayName: "I SPY Spooky Mansion"
        ),
        GameInfo(
            id: "i-spy-treasure-hunt",
            title: "I SPY Treasure Hunt",
            diskCount: 1,
            internalGameExePath: "/Program Files (x86)/Scholastic/I SPY Treasure Hunt/ISPY_Treasure.exe",
            program: "scholastic/i-spy-treasure-hunt",
            displayName: "I SPY Treasure Hunt"
        ),
        GameInfo(
            id: "incredible-machine-2",
            title: "The Incredible Machine 2",
            diskCount: 1,
            gameEngine: .dosbox,
            internalGameExePath: "/TIM2/START.BAT",
            detectionAliases: ["TIM_2_CD"],
            program: "sierra/incredible-machine-2",
            displayName: "The Incredible Machine 2"
        ),
        GameInfo(
            id: "lost-mind-of-dr-brain",
            title: "The Lost Mind of Dr. Brain",
            diskCount: 1,
            internalGameExePath: "/otvdm/otvdmw.exe",
            detectionAliases: ["DRBRAIN3IBM"],
            program: "sierra/lost-mind-of-dr-brain",
            displayName: "The Lost Mind of Dr. Brain"
        ),
        GameInfo(
            id: "time-warp-of-dr-brain",
            title: "The Time Warp of Dr. Brain",
            diskCount: 1,
            graphics: .directDraw,
            internalGameExePath: "/SIERRA/DRBRAIN4/DRBRAIN4.EXE",
            detectionAliases: ["DRBRAIN4", "DB4_1022"],
            program: "sierra/time-warp-of-dr-brain",
            displayName: "The Time Warp of Dr. Brain"
        ),
        GameInfo(
            id: "bioscopia",
            title: "Bioscopia",
            diskCount: 2,
            internalGameExePath: "/Program Files/Tivola/Bioscopia/Bioscopia.exe",
            detectionAliases: ["BIOSCOPIA_INSTALL", "Bioscopia Install"],
            program: "tivola/bioscopia",
            displayName: "Bioscopia"
        ),
        GameInfo(
            id: "webmaster",
            title: "Webmaster",
            diskCount: 1,
            internalGameExePath: "/webmaster-cd/disk-1/Webmaster.exe",
            program: "tivola/webmaster",
            displayName: "Webmaster"
        ),
        GameInfo(
            id: "secrets-can-kill",
            title: "Secrets Can Kill",
            diskCount: 2,
            gameEngine: .scummvm,
            program: "nancy-drew/secrets-can-kill",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Secrets Can Kill"
        ),
        GameInfo(
            id: "secrets-can-kill-remastered",
            title: "Secrets Can Kill Remastered",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Nancy Drew SCK/Secrets.exe",
            steam: .init(appID: 42210, installDir: "Nancy Drew Secrets Can Kill", exe: "Secrets.exe"),
            bigFish: 6180,
            detectionAliases: ["nancy drew sck"],
            program: "nancy-drew/secrets-can-kill-remastered",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Secrets Can Kill Remastered"
        ),
        GameInfo(
            id: "stay-tuned",
            title: "Stay Tuned for Danger",
            diskCount: 1,
            gameEngine: .scummvm,
            detectionCodes: ["STFD"],
            program: "nancy-drew/stay-tuned",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Stay Tuned for Danger"
        ),
        GameInfo(
            id: "haunted-mansion",
            title: "Message in a Haunted Mansion",
            diskCount: 1,
            gameEngine: .scummvm,
            steam: .init(appID: 615770, installDir: "Nancy Drew Message in a Haunted Mansion", exe: nil),
            bigFish: 5517,
            program: "nancy-drew/haunted-mansion",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Message in a Haunted Mansion"
        ),
        GameInfo(
            id: "royal-tower",
            title: "Treasure in the Royal Tower",
            diskCount: 1,
            gameEngine: .scummvm,
            steam: .init(appID: 615780, installDir: "Nancy Drew Treasure in the Royal Tower", exe: nil),
            bigFish: 5229,
            program: "nancy-drew/royal-tower",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Treasure in the Royal Tower"
        ),
        GameInfo(
            id: "final-scene",
            title: "The Final Scene",
            diskCount: 1,
            gameEngine: .scummvm,
            steam: .init(appID: 615730, installDir: "Nancy Drew The Final Scene", exe: nil),
            bigFish: 5230,
            program: "nancy-drew/final-scene",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The Final Scene"
        ),
        GameInfo(
            id: "scarlet-hand",
            title: "Secret of the Scarlet Hand",
            diskCount: 1,
            gameEngine: .scummvm,
            steam: .init(appID: 31890, installDir: "Nancy Drew Secret of the Scarlet Hand", exe: nil),
            bigFish: 5087,
            program: "nancy-drew/scarlet-hand",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Secret of the Scarlet Hand"
        ),
        GameInfo(
            id: "ghost-dogs",
            title: "Ghost Dogs of Moon Lake",
            diskCount: 1,
            gameEngine: .scummvm,
            steam: .init(appID: 31850, installDir: "Nancy Drew Ghost Dogs of Moon Lake", exe: nil),
            bigFish: 2493,
            program: "nancy-drew/ghost-dogs",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Ghost Dogs of Moon Lake"
        ),
        GameInfo(
            id: "haunted-carousel",
            title: "The Haunted Carousel",
            diskCount: 1,
            graphics: .directDraw,
            internalGameExePath: "/Nancy Drew/The Haunted Carousel/Game.exe",
            steam: .init(appID: 31820, installDir: "Nancy Drew The Haunted Carousel", exe: "Game.exe"),
            bigFish: 2387,
            program: "nancy-drew/haunted-carousel",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The Haunted Carousel"
        ),
        GameInfo(
            id: "deception-island",
            title: "Danger on Deception Island",
            diskCount: 1,
            graphics: .directDraw,
            internalGameExePath: "/Nancy Drew/Danger on Deception Island/Game.exe",
            steam: .init(appID: 31840, installDir: "Nancy Drew Danger on Deception Island", exe: "Game.exe"),
            bigFish: 1545,
            program: "nancy-drew/deception-island",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Danger on Deception Island"
        ),
        GameInfo(
            id: "shadow-ranch",
            title: "The Secret of Shadow Ranch",
            diskCount: 1,
            graphics: .directDraw,
            internalGameExePath: "/Nancy Drew/Secret of Shadow Ranch/Game.exe",
            steam: .init(appID: 572740, installDir: "Nancy Drew The Secret of Shadow Ranch", exe: "Game.exe"),
            offersSteamLaunchChoice: true,
            bigFish: 7041,
            program: "nancy-drew/shadow-ranch",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The Secret of Shadow Ranch"
        ),
        GameInfo(
            id: "blackmoor-manor",
            title: "Curse of Blackmoor Manor",
            diskCount: 1,
            graphics: .directDraw,
            internalGameExePath: "/Nancy Drew/The Curse of Blackmoor Manor/Game.exe",
            steam: .init(appID: 31830, installDir: "Nancy Drew Curse of Blackmoor Manor", exe: "Game.exe"),
            bigFish: 1439,
            program: "nancy-drew/blackmoor-manor",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Curse of Blackmoor Manor"
        ),
        GameInfo(
            id: "old-clock",
            title: "Secret of the Old Clock",
            diskCount: 1,
            graphics: .directDraw,
            internalGameExePath: "/Nancy Drew/Secret of the Old Clock/Game.exe",
            steam: .init(appID: 31880, installDir: "Nancy Drew Secret of the Old Clock", exe: "Game.exe"),
            offersSteamLaunchChoice: true,
            bigFish: 1297,
            program: "nancy-drew/old-clock",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Secret of the Old Clock"
        ),
        GameInfo(
            id: "blue-moon",
            title: "Last Train to Blue Moon Canyon",
            diskCount: 2,
            graphics: .directDraw,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/Last Train to Blue Moon Canyon/Game.exe",
            steam: .init(appID: 31810, installDir: "Nancy Drew Last Train to Blue Moon Canyon", exe: "Game.exe"),
            bigFish: 1111,
            program: "nancy-drew/blue-moon",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Last Train to Blue Moon Canyon"
        ),
        GameInfo(
            id: "danger-by-design",
            title: "Danger by Design",
            diskCount: 2,
            graphics: .directDraw,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/Danger by Design/Game.exe",
            steam: .init(appID: 31800, installDir: "Nancy Drew Danger by Design", exe: "Game.exe"),
            bigFish: 1207,
            program: "nancy-drew/danger-by-design",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Danger by Design"
        ),
        GameInfo(
            id: "kapu-cave",
            title: "The Creature of Kapu Cave",
            diskCount: 2,
            graphics: .directDraw,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/The Creature of Kapu Cave/Game.exe",
            steam: .init(appID: 31900, installDir: "Nancy Drew The Creature of Kapu Cave", exe: "Game.exe"),
            bigFish: 2491,
            program: "nancy-drew/kapu-cave",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The Creature of Kapu Cave"
        ),
        GameInfo(
            id: "white-wolf",
            title: "The White Wolf of Icicle Creek",
            diskCount: 2,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/The White Wolf of Icicle Creek/Game.exe",
            steam: .init(appID: 31930, installDir: "Nancy Drew - The White Wolf of Icicle Creek", exe: "Game.exe"),
            bigFish: 2435,
            program: "nancy-drew/white-wolf",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The White Wolf of Icicle Creek"
        ),
        GameInfo(
            id: "crystal-skull",
            title: "Legend of the Crystal Skull",
            diskCount: 2,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/Legend of the Crystal Skull/Game.exe",
            steam: .init(appID: 31860, installDir: "Nancy Drew Legend of The Crystal Skull", exe: "Game.exe"),
            bigFish: 2234,
            program: "nancy-drew/crystal-skull",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Legend of the Crystal Skull"
        ),
        GameInfo(
            id: "phantom-of-venice",
            title: "The Phantom of Venice",
            diskCount: 2,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/The Phantom of Venice/PhantomOfVenice.exe",
            steam: .init(appID: 31920, installDir: "Nancy Drew The Phantom of Venice", exe: "PhantomOfVenice.exe"),
            bigFish: 2556,
            program: "nancy-drew/phantom-of-venice",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The Phantom of Venice"
        ),
        GameInfo(
            id: "castle-malloy",
            title: "The Haunting of Castle Malloy",
            diskCount: 2,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/The Haunting of Castle Malloy/CastleMalloy.exe",
            steam: .init(appID: 31910, installDir: "Nancy Drew The Haunting of Castle Malloy", exe: "CastleMalloy.exe"),
            bigFish: 2699,
            program: "nancy-drew/castle-malloy",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The Haunting of Castle Malloy"
        ),
        GameInfo(
            id: "seven-ships",
            title: "Ransom of the Seven Ships",
            diskCount: 2,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/Ransom of the Seven Ships/Ransom.exe",
            steam: .init(appID: 31980, installDir: "Nancy Drew Ransom of the Seven Ships", exe: "Ransom.exe"),
            program: "nancy-drew/seven-ships",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Ransom of the Seven Ships"
        ),
        GameInfo(
            id: "waverly-academy",
            title: "Warnings at Waverly Academy",
            diskCount: 2,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/Warnings at Waverly Academy/Waverly.exe",
            steam: .init(appID: 43600, installDir: "Nancy Drew Warnings at Waverly Academy", exe: "Waverly.exe"),
            bigFish: 5386,
            program: "nancy-drew/waverly-academy",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Warnings at Waverly Academy"
        ),
        GameInfo(
            id: "trail-of-the-twister",
            title: "Trail of the Twister",
            diskCount: 2,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/Trail of the Twister/Twister.exe",
            steam: .init(appID: 42230, installDir: "Nancy Drew Trail of the Twister", exe: "Twister.exe"),
            bigFish: 6262,
            program: "nancy-drew/trail-of-the-twister",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Trail of the Twister"
        ),
        GameInfo(
            id: "waters-edge",
            title: "Shadow at the Water's Edge",
            diskCount: 2,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/Shadow at the Water's Edge/Shadow.exe",
            steam: .init(appID: 200080, installDir: "Nancy Drew - Shadow Waters Edge", exe: "Shadow.exe"),
            bigFish: 6327,
            detectionAliases: ["shadow waters edge"],
            program: "nancy-drew/waters-edge",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Shadow at the Water's Edge"
        ),
        GameInfo(
            id: "captive-curse",
            title: "The Captive Curse",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Nancy Drew/The Captive Curse/Captive.exe",
            steam: .init(appID: 42220, installDir: "Nancy Drew The Captive Curse", exe: "Captive.exe"),
            bigFish: 7178,
            detectionCodes: ["CAP"],
            program: "nancy-drew/captive-curse",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The Captive Curse"
        ),
        GameInfo(
            id: "alibi-in-ashes",
            title: "Alibi in Ashes",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Her Interactive/Nancy Drew Alibi in Ashes/Alibi.exe",
            steam: .init(appID: 202670, installDir: "Nancy Drew Alibi in Ashes", exe: "Alibi.exe"),
            bigFish: 7313,
            program: "nancy-drew/alibi-in-ashes",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Alibi in Ashes"
        ),
        GameInfo(
            id: "lost-queen",
            title: "Tomb of the Lost Queen",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Her Interactive/Tomb of the Lost Queen/Tomb.exe",
            steam: .init(appID: 210230, installDir: "Nancy Drew - Tomb of the Lost Queen", exe: "Tomb.exe"),
            bigFish: 8059,
            program: "nancy-drew/lost-queen",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Tomb of the Lost Queen"
        ),
        GameInfo(
            id: "deadly-device",
            title: "The Deadly Device",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Her Interactive/The Deadly Device/DeadlyDevice.exe",
            steam: .init(appID: 220420, installDir: "Nancy Drew - TheDeadlyDevice", exe: "DeadlyDevice.exe"),
            bigFish: 5587,
            program: "nancy-drew/deadly-device",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The Deadly Device"
        ),
        GameInfo(
            id: "thornton-hall",
            title: "Ghost of Thornton Hall",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Her Interactive/Ghost of Thornton Hall/Thornton.exe",
            steam: .init(appID: 226820, installDir: "Nancy Drew The Ghost of Thornton Hall", exe: "Thornton.exe"),
            bigFish: 8778,
            detectionCodes: ["GTH"],
            program: "nancy-drew/thornton-hall",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Ghost of Thornton Hall"
        ),
        GameInfo(
            id: "silent-spy",
            title: "The Silent Spy",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Her Interactive/The Silent Spy/Spy.exe",
            steam: .init(appID: 572730, installDir: "Nancy Drew The Silent Spy", exe: "Spy.exe"),
            bigFish: 8862,
            detectionCodes: ["SPY"],
            program: "nancy-drew/silent-spy",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The Silent Spy"
        ),
        GameInfo(
            id: "shattered-medallion",
            title: "The Shattered Medallion",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Her Interactive/The Shattered Medallion/Medallion.exe",
            steam: .init(appID: 572720, installDir: "Nancy Drew The Shattered Medallion", exe: "Medallion.exe"),
            bigFish: 11150,
            detectionCodes: ["MED"],
            program: "nancy-drew/shattered-medallion",
            series: "Nancy Drew",
            displayName: "Nancy Drew - The Shattered Medallion"
        ),
        GameInfo(
            id: "labyrinth-of-lies",
            title: "Labyrinth of Lies",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Her Interactive/Labyrinth of Lies/Labyrinth.exe",
            steam: .init(appID: 572710, installDir: "Nancy Drew Labyrinth of Lies", exe: "Labyrinth.exe"),
            bigFish: 14014,
            detectionCodes: ["LIE"],
            program: "nancy-drew/labyrinth-of-lies",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Labyrinth of Lies"
        ),
        GameInfo(
            id: "sea-of-darkness",
            title: "Sea of Darkness",
            diskCount: 1,
            graphics: .direct3D,
            internalGameExePath: "/Program Files (x86)/Her Interactive/Sea of Darkness/SeaOfDarkness.exe",
            steam: .init(appID: 572700, installDir: "Nancy Drew The Sea of Darkness", exe: "SeaOfDarkness.exe"),
            bigFish: 18045,
            detectionCodes: ["SEA"],
            program: "nancy-drew/sea-of-darkness",
            series: "Nancy Drew",
            displayName: "Nancy Drew - Sea of Darkness"
        ),
    ]
}
