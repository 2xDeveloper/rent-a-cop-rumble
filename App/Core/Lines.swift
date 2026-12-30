import Foundation

// All text that events refer to by id (dispatcher callouts, barks, popups, task text, awards).
// Ids are the index of the key in the sorted key list, so every phone (same build) agrees.
// Keys are namespaced: "disp.*" dispatcher, "upd.*" incident updates, "bark.*" NPC speech, "pop.*" popups,
// "task.*", "award.*", "ui.*". Each key has variants; pick one with a seed. Placeholders filled on the phone:
// {store} {level} {exit} {name} {n}.
// Tone: deadpan, dry, specific.

enum Lines {
    /// Each part of the game has its own table (LinesCombat / LinesIncidents / LinesHUD / LinesVehicles /
    /// LinesRoles) and they are merged here. Keys must be unique across all tables (`duplicateKeys` lists clashes;
    /// the first table wins). Ids stay "index in the sorted key list" (same build = same ids on every phone).
    static let table: [String: [String]] = {
        var t = baseTable
        for part in extraTables { for (k, v) in part where t[k] == nil { t[k] = v } }
        return t
    }()
    static let extraTables: [[String: [String]]] = [combatTable, incidentTable, hudTable, vehicleTable, rolesTable]
    /// Keys defined in more than one table (should be empty; tests check it).
    static var duplicateKeys: [String] {
        var seen = Set(baseTable.keys)
        var dup: [String] = []
        for part in extraTables { for k in part.keys { if seen.contains(k) { dup.append(k) } else { seen.insert(k) } } }
        return dup.sorted()
    }

    static let baseTable: [String: [String]] = [
        // MARK: dispatcher callouts (one key per incident kind; broken has three)
        "disp.shoplifter": [
            "All units, possible shoplifter in {store}, {level}. Hoodie, big pockets, acting casual.",
            "{store}, {level}. Man in a winter coat. It is August. Check his pockets and his story.",
            "Shoplifter at {store}. Witness says he 'did a little walk, then a big walk'. Go.",
            "Alarm-adjacent behavior at {store}, {level}. Subject is holding eleven things and one receipt.",
        ],
        "disp.pickpocket": [
            "Possible pickpocket working {level}. No description. He is, quote, 'very forgettable'.",
            "Multiple shoppers on {level} report lighter wallets. Suspect looks like everybody. Stay close to the crowd.",
            "Pickpocket on {level}. Last seen bumping into someone and apologizing way too much.",
        ],
        "disp.fight": [
            "Fight in progress, {level}, near {store}. Two adults. Allegedly.",
            "Brawl outside {store}, {level}. It started over a parking spot. We are inside. Nobody knows.",
            "{level}, near {store}: a disagreement has become a sport. Please intervene before there is merch.",
            "Fight near {store}. Bystanders are filming, none are helping. Standard turnout.",
        ],
        "disp.tagger": [
            "Somebody's spray painting {store} on {level}. It's not even good.",
            "Graffiti in progress at {store}, {level}. Suspect is signing it. Twice.",
            "Tagger at {store}. He brought his own stool. This is a lifestyle.",
        ],
        "disp.smasher": [
            "Guest is attacking a machine near {store}, {level}. The machine has not said anything.",
            "Vandalism near {store}, {level}. Man is hitting glass and yelling about change.",
            "{level}, near {store}: something is being smashed and it is not a metaphor.",
            "Man versus vending machine, {level}. The machine is winning on principle.",
        ],
        "disp.angryGuest": [
            "We have a guest at {store} who would like to speak to a manager. You're the manager now.",
            "Customer dispute at {store}, {level}. It's about a coupon that expired in 2019.",
            "{store}: a woman wants a refund for something she did not buy here. Clerk is hiding behind a rack.",
            "Escalating return at {store}, {level}. She has a binder.",
        ],
        "disp.fountainGuy": [
            "There's a man in the fountain. Again. Same man.",
            "Man in the fountain, center court. He says he's 'baptizing the pennies'. Please remove him.",
            "Fountain, L1. Guy is doing laps. Nobody invited him to do laps.",
        ],
        "disp.lostKid": [
            "Lost child near {store}, {level}. Bring them to the Info Desk.",
            "Small crying person near {store}, {level}. Missing one parent, one shoe. Info Desk please.",
            "Lost kid on {level}, near {store}. Kid is calm. Kid is not calm. Kid is mixed. Go.",
        ],
        "disp.raccoon": [
            "Raccoon in the food court. It has fries. It will not share.",
            "Animal in the food court, L2. Describing it as 'a raccoon with plans'. Remove it.",
            "Food court, L2: raccoon has taken a hostage. The hostage is a basket of fries.",
        ],
        "disp.mascot": [
            "A person in a hot dog suit is running through the mall and striking shoppers. This is not on the schedule.",
            "Mascot loose on {level}. It is the hot dog. It was not hired by us. It is not slowing down.",
            "Giant hot dog, {level}, knocking people over. Witnesses say 'he's committed to the bit'.",
        ],
        "disp.skaters": [
            "Two teens on skateboards doing laps on {level}. Bring them back to the ground. Gently, then not.",
            "Skaters on {level}. One of them keeps shouting 'trick!' and then not doing one.",
            "Skateboards indoors, {level}. A sign on every door says no. They are above the sign.",
        ],
        "disp.influencer": [
            "A man is filming a dance with a ring light at the escalators on {level}. Nobody can get through.",
            "Influencer blocking the escalator, {level}. He needs 'just one more take'. It has been forty.",
            "Escalator traffic stopped on {level}: ring light, tripod, and a man who says 'content'.",
        ],
        "disp.lotionGuy": [
            "Kiosk guy near {store}, {level}, chasing shoppers with lotion. They did not ask for lotion.",
            "Lotion kiosk salesman has left his kiosk and is pursuing customers. Please give him a no he can hear.",
            "{level}, center concourse: man with a sample jar is closing on shoppers. Do not let him touch your hands.",
        ],
        "disp.spill": [
            "Spill near {store}, {level}. Someone is going to slip and it is going to be on camera.",
            "Wet floor near {store}, {level}. There is no sign. There is a puddle with ambition.",
            "Liquid of unknown origin outside {store}, {level}. Mop it before it becomes a story.",
        ],
        "disp.broken.panel": [
            "Electrical panel sparking near {store}, {level}. Do not lick it. Fix it.",
            "Wall panel on {level} is making noises and a small light show. Fix it before the light show gets a sequel.",
            "Panel on {level} near {store} is smoking politely. FIX it.",
        ],
        "disp.broken.escalator": [
            "Escalators near {store} have stopped. They are now stairs. People are upset about stairs. Fix the panel.",
            "Escalator pair is down near {store}, {level}. Shoppers are standing on it, waiting. Fix it.",
            "Dead escalator, {level}. Please find the panel and apply percussive maintenance.",
        ],
        "disp.broken.sign": [
            "The sign at {store}, {level} is flickering. It spells something else every few seconds. Please fix it.",
            "{store}'s sign is strobing. A shopper has asked if there's a rave. Fix it.",
            "Sign outside {store} is half dead, half haunted. Reset the breaker.",
        ],
        "disp.open": [
            "Shift is live. Radios on, shoes on. Please act like adults at a high level.",
            "We are open. Everyone behave. That includes you, Security.",
        ],
        "disp.closing": [
            "It is 9:30. The mall is closed. Please escort anyone who is still shopping, kindly, to a door.",
            "Closing time. Lights stay on, people go out. Politely, then not politely.",
        ],

        // MARK: incident updates
        "upd.bolt.west": [
            "Suspect is running for the West Entrance.",
            "He's heading for the West Entrance. Cardio is a factor.",
        ],
        "upd.bolt.north": [
            "Suspect is running for the North Entrance.",
            "He's heading for the North Entrance. He knows the north doors.",
        ],
        "upd.bolt.south": [
            "Suspect is running for the South Entrance.",
            "He's heading for the South Entrance. Don't let the doors open for him.",
        ],
        "upd.bolt.east": [
            "Suspect is running for MAYBE'S exit.",
            "He's cutting through MAYBE'S toward the East doors. Someone get the perfume sprayers.",
        ],
        "upd.alarm": [
            "Store alarm at {store}. Suspect is moving. He is not casual anymore.",
            "{store} gate just went off. He is walking faster than he was.",
        ],
        "upd.spotted": [
            "Pickpocket confirmed. He knows you know. He is leaving.",
            "Got eyes on the pickpocket. He is already apologizing to the wall.",
        ],
        "upd.fightSpread": [
            "The fight is growing. Someone brought a friend.",
            "Another person joined the fight. Nobody was asked.",
        ],
        "upd.graffitiDone": [
            "The tag is finished. It's bigger than the sign. He is leaving.",
            "Graffiti complete. He has stepped back to admire it. Move.",
        ],
        "upd.kid": [
            "Kid is with a guard. Bring them to the Info Desk.",
            "Kid located. The kid has chosen a guard. Info Desk.",
        ],
        "upd.escaped": [
            "Suspect has left the building. So have the receipts.",
            "He's gone. The door shut behind him very smoothly.",
        ],
        "upd.fountainOut": [
            "Man is out of the fountain. He has opinions. Cuff him.",
            "He's out. He is wet. He is not sorry.",
        ],
        "upd.talkedDown": [
            "The guest has accepted a coupon and a sandwich. She leaves, but she'll be back.",
            "Dispute resolved without violence. We'll need to restock the coupons.",
        ],
        "upd.mascotHead": [
            "The mascot is now just a man. The head is on the floor. Please do not make eye contact with it.",
        ],
        "upd.raccoonGone": [
            "Raccoon is gone. So is a large order of fries.",
        ],
        "upd.arrest": [
            "Suspect in custody. Dispatch is mildly impressed.",
            "Suspect in cuffs. Escort to the door, please.",
        ],

        // MARK: popups
        "pop.arrest": ["ARREST", "BUSTED", "IN CUFFS"],
        "pop.friendlyFire": ["FRIENDLY FIRE", "WRONG GUY", "OOPS"],
        "pop.complaint": ["COMPLAINT FILED", "SOMEONE CALLED YOUR MANAGER", "CUSTOMER NOTICED"],
        "pop.resolved": ["RESOLVED", "CASE CLOSED", "HANDLED"],
        "pop.failed": ["FAILED", "THEY GOT AWAY", "NOT HANDLED"],
        "pop.task": ["TASK DONE", "CLOCKED IN", "GOLD STAR"],
        "pop.fixed": ["FIXED", "TURNED OFF AND ON"],
        "pop.scrubbed": ["SCRUBBED", "ART REMOVED"],
        "pop.mopped": ["MOPPED", "DRY"],
        "pop.trash": ["TRASH EMPTIED", "SOMEONE'S PROBLEM NOW"],
        "pop.trashPanda": ["TRASH PANDA", "NICE SHOT"],
        "pop.kidHome": ["KID RETURNED", "FOUND THE PARENT"],
        "pop.wallet": ["WALLET GONE", "SOMEONE'S LIGHTER"],
        "pop.stolen": ["STOLEN", "IT'S GONE"],
        "pop.style": ["STYLE POINTS", "NICE"],
        "pop.suplex": ["SUPLEX", "SUPLEX CITY", "GERMAN ENGINEERING"],
        "pop.armbar": ["ARMBAR", "TAPPED OUT", "BLUE BELT ENERGY"],
        "pop.railing": ["OVER THE RAILING", "SPECIAL DELIVERY", "LIABILITY"],
        "disp.broken": ["Something's broken near {store}, {level}. Go poke it with a screwdriver."],
        "pop.talked": ["TALKED DOWN", "MANAGER ENERGY"],
        "pop.helping": ["COME WITH ME", "KID ATTACHED"],
        "pop.closing": ["MALL CLOSED", "CLOSING TIME"],
        "pop.shift": ["SHIFT STARTED", "CLOCK IN"],
        "pop.carryOn": ["CARRY ON", "NOTHING TO SEE"],
        "pop.pickup": ["GOT IT", "PICKED UP"],

        // MARK: patrol tasks (personal task text; {store} {level} come from the task)
        "task.checkIn": ["Check the doors at the {exit}. They are doors. Look at them.", "Go stand by the {exit} and look like you know things."],
        "task.checkIn.west": ["Check the doors at the West Entrance. They are doors. Look at them.",
                              "Walk to the West Entrance and be seen. Seen is the job."],
        "task.checkIn.north": ["Check the doors at the North Entrance. Make eye contact with the doors.",
                               "North Entrance check-in. Do not open anything."],
        "task.checkIn.south": ["Check the doors at the South Entrance. Stand there for a bit.",
                               "South Entrance check-in. The doors have not been checked since lunch."],
        "task.checkIn.east": ["Check the doors at MAYBE'S exit. Walk through the perfume at your own risk.",
                              "East doors check-in. Wave at anything with a pulse."],
        "task.checkIn.info": ["Check in at the Info Desk. The Info Desk has not been checked in on.",
                              "Report to the Info Desk. The lady there is waiting. She has waited a long time."],
        "task.checkIn.fountain": ["Walk by the fountain and make sure it is only water. And no man."],
        "task.fix": ["Tighten the electrical panel on {level}. It's loose. It's been loose since 2009.",
                     "Check the wall panel on {level}. It hums. Make it hum less."],
        "task.mop": ["Mop up the spill near {store}, {level}. Walk up and hit MOP.",
                     "There is a spill near {store}. Management says 'it's coffee' and offered no further comfort."],
        "task.scrub": ["Scrub the graffiti by {store}, {level}. Hit SCRUB and stand still.",
                       "Someone tagged {store}. Scrub it off before it becomes a landmark."],
        "task.trash": ["Empty the trash can near {store}, {level}. Hit EMPTY and breathe through your mouth.",
                       "The trash can near {store} is full. You can tell from here."],
        "task.fetch0": ["Get a pretzel from UNCLE DAN'S PRETZELS in the food court. The boss asked nicely. Once.",
                        "The boss wants a pretzel from UNCLE DAN'S on L2. He said 'extra salt'. Then he said it again."],
        "task.fetch1": ["Bring the pretzel to the Security Office. Do not eat it.",
                        "Pretzel in hand. Security Office. Straight there. Do not look at it."],
        "task.escort0": ["An elderly gentleman on {level} wants to be walked to {store}. Go and find him.",
                         "A man in a visor on {level} needs an escort to {store}. He says he knows the way. He does not."],
        "task.escort1": ["Walk him to {store}. Slowly. He has opinions about the pace.",
                         "Escort to {store}. He walks at his own speed, which is a speed."],

        // MARK: barks (short; NPC speech bubbles)
        "bark.flee": ["AAAAH!", "Nope nope nope!", "Oh no oh no oh no", "Why is it always my day", "RUN!", "Not the taser!"],
        "bark.film": ["Are you getting this?", "Hold on, this is going straight to my story.", "I'm sending this to my mom.",
                      "Don't tell them I'm filming.", "Best mall visit ever."],
        "bark.cheer": ["YEAH!", "Get him!", "Mall cop! Mall cop!", "Finally, something happens here."],
        "bark.laugh": ["Ha! Did you see that?", "The cop fell. The cop FELL.", "Somebody get that on camera.",
                       "He's fine. He's fine. HA.", "Man down. Man down. Okay I'm done."],
        "bark.elder": ["In my day you'd get a phone call.", "I'm not moving.", "These shoes were on sale.",
                       "Is this the line for something?"],
        "bark.kidCry": ["I want my mom!", "I lost my mom and my shoe!", "Where's the sprinkles guy?",
                        "*sniff* ...I'm fine. I'm not fine."],
        "bark.kidFollow": ["Are you a real cop?", "Can I hold the taser?", "My mom said don't talk to you.", "Do you have snacks?"],
        "bark.thief": ["Nothing to see here.", "I'm just holding these for a friend.", "Is this an exit? I'm looking for an exit.",
                       "I always walk like this."],
        "bark.thiefRun": ["Not today, officer!", "I have rights and cardio!", "I'm allergic to cuffs!", "Tell my mother I was shopping!"],
        "bark.pickpocket": ["Sorry! Sorry!", "Excuse me. Pardon me. Apologies.", "Oh, you dropped nothing, never mind.",
                            "Don't look in your pocket."],
        "bark.brawler": ["You wanna go?!", "Say it again!", "I'll take both of you!", "That's my pretzel!", "Hold my phone!"],
        "bark.tagger": ["It's art.", "You don't understand it.", "That's a Banksy.", "It's a metaphor."],
        "bark.smasher": ["It ate my dollar!", "Gimme my chips!", "I paid for this!", "It looked at me!"],
        "bark.angryGuest": ["I want to speak to your manager!", "I've been coming here since before you were born. Specifically before.",
                       "This is unacceptable and also not my fault.", "Do you know who I am? Neither do I, but I'm upset.",
                       "I will be writing a review."],
        "bark.angryGuestSlap": ["HANDS OFF THE CARDIGAN!", "How DARE you!"],
        "bark.drunk": ["The water's fine!", "I'm a fish now.", "Marco!", "Join me. Join me.", "Everybody out of my pool."],
        "bark.mascot": ["*muffled hot dog noises*", "*mustard noises*", "*enthusiastic bun sounds*"],
        "bark.skater": ["Radical!", "Watch out!", "Kickflip! ...it was a kickflip.", "Not the board!"],
        "bark.influencer": ["Hey guys, welcome back to the mall.", "Smash that like button.", "One more take, one more take.",
                            "Guys, I'm literally blocked rn."],
        "bark.lotion": ["Try the lotion?", "Your hands, sir. Look at them.", "Dead Sea. Dead sea. Dead.", "Just one sample, ma'am."],
        "bark.raccoon": ["*chittering*", "*crunch*", "*aggressive fry noises*"],
        "bark.clerk": ["This is not my job.", "I just work here.", "Please. Just... please.", "I get paid in coupons."],
        "bark.foodWorker": ["Next!", "Pretzel's ready!", "Your number is... we lost the numbers.", "That's the last one."],
        "bark.cuffed": ["This is mall brutality!", "You'll hear from my lawyer. He's my cousin.", "I know my rights. Most of them.",
                        "These are too tight and also too loose."],
        "bark.botOops": ["Sorry!", "That was the other guy!", "Not you. Okay, a little you.", "Misfire!"],
        "bark.bot": ["On it.", "Copy.", "I got him!", "Stay back, citizens!", "Radio says go."],
        "bark.wallet": ["Hey... where's my wallet?", "I had a wallet.", "Did I have a wallet?"],

        // MARK: shift / report text
        "ui.shift1": ["MONDAY. Nothing ever happens on Mondays."],
        "ui.shift2": ["TUESDAY. Slightly more happens on Tuesdays."],
        "ui.shift3": ["FRIDAY NIGHT. The teens have arrived and brought their opinions."],
        "ui.shift4": ["SATURDAY. The mall is packed. The parking lot is a place of sorrow."],
        "ui.shift5": ["BLACK FRIDAY. There are doors. People are on the other side of the doors. God help the doors."],
        "ui.shift6": ["OVERTIME. Nobody remembers why we're still here."],
        "ui.closing": ["It's 9:30. Shoppers are being asked to leave. They are not being nice about it."],
        "ui.fired": ["YOU'RE ALL FIRED. The mall's rating hit zero. A manager showed up and said 'wow'."],
        "ui.grade0": ["A. Management cried a little. In a good way."],
        "ui.grade1": ["B. Fine. Genuinely fine. A fine mall cop shift."],
        "ui.grade2": ["C. The mall is still standing. Mostly."],
        "ui.grade3": ["D. Customers had some concerns. Several of them were about you."],
        "ui.grade4": ["F. We're calling it a learning experience, for us."],
        "ui.tip.move": ["Left thumb to walk, push to the edge to sprint. Right thumb to look."],
        "ui.tip.radio": ["Dispatch calls come over the radio. Your GPS line shows the way."],
        "ui.tip.cuff": ["Take them down first, then CUFF. Down guys stay down."],
        "ui.tip.task": ["Your personal task is at the top. Do it between emergencies."],
        "ui.tip.taser": ["Tasers have two shots. Friends count as targets. Try not to."],

        // MARK: award titles
        "award.employee": ["EMPLOYEE OF THE SHIFT", "TEACHER'S PET OF SECURITY"],
        "award.mostTased": ["MOST TASED", "HUMAN LIGHTNING ROD"],
        "award.liability": ["LIABILITY", "THE MALL'S LAWYER IS ON THE LINE"],
        "award.suplexCity": ["SUPLEX CITY", "ALL SUPLEX NO HALF-MEASURES"],
        "award.ranOver": ["RAN OVER THE MOST SHOPPERS", "SCOOTER SAFETY ENTHUSIAST"],
        "award.taserHappy": ["TASER HAPPY", "TRIGGER DISCIPLINE: NONE"],
        "award.yeeter": ["RAILING INSPECTOR", "GRAVITY'S BEST FRIEND"],
        "award.arrests": ["MALL COP", "ARRESTED DEVELOPMENT"],
        "award.tasks": ["GOLD STAR JANITOR", "PRETZEL COURIER OF THE YEAR"],
        "award.armbar": ["TAP, TAP, TAP", "JIU-JITSU AT THE FOOD COURT"],
        "award.fell": ["GRAVITY'S FAVORITE", "FLOOR ENTHUSIAST"],
        "award.complaints": ["COMPLAINT DEPARTMENT'S FAVORITE", "CUSTOMER SERVICE: NEGATIVE"],
    ]
    static let keys: [String] = table.keys.sorted()
    private static let index: [String: UInt16] = {
        var d: [String: UInt16] = [:]
        for (i, k) in keys.enumerated() { d[k] = UInt16(i + 1) }
        return d
    }()

    /// Id for a key (0 if the key doesn't exist).
    static func id(_ key: String) -> UInt16 { index[key] ?? 0 }
    static func key(_ id: UInt16) -> String? { id == 0 || Int(id) > keys.count ? nil : keys[Int(id) - 1] }
    /// Text for an id; `variant` picks among the variants (use a stable seed, e.g. the incident id).
    static func text(_ id: UInt16, variant: Int = 0) -> String {
        guard let k = key(id), let v = table[k], !v.isEmpty else { return "" }
        return v[abs(variant) % v.count]
    }
    static func text(_ key: String, variant: Int = 0) -> String { text(id(key), variant: variant) }
    static func fill(_ s: String, store: String = "", level: String = "", exit: String = "", name: String = "", n: Int = 0) -> String {
        s.replacingOccurrences(of: "{store}", with: store)
            .replacingOccurrences(of: "{level}", with: level)
            .replacingOccurrences(of: "{exit}", with: exit)
            .replacingOccurrences(of: "{name}", with: name)
            .replacingOccurrences(of: "{n}", with: String(n))
    }
}
