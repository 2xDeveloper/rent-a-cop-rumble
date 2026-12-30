import Foundation

// Lines for the incidents: disp.<IncKind> callouts (3+ variants each), disp.surge, upd.*, bark.*, pop.*,
// stmt.* statements, clue.* witness/CCTV clues, q.* interview questions + answers, night + LOCKUP + monster radio.
// Merged into Lines.table (see Lines.swift). Keys must be unique across all tables.
// Placeholders: radio lines get {store} {level} from the incident; statements / clues get {name} = PersonDesc of the
// event's b (the person blamed / pointed at). Barks get no placeholders.
// Tone: a tired dispatcher who has seen too much. The scary lines are short and quiet.

extension Lines {
    static let incidentTable: [String: [String]] = [
        // MARK: dispatcher callouts (funny)
        "disp.clawKid": [
            "Claw machine near {store}. There's a little man in there sittin' on the teddy bears like he runs the place. Mama's slappin' the glass. Go get him before somebody wins him.",
            "There is a child inside the claw machine near {store}. He is not a prize. Parent is aware. Parent is loud.",
            "{store}, {level}: kid climbed into the claw machine through the prize door. He's sitting on the stuffed animals like a dragon. Get him out.",
            "Claw machine near {store}. One kid inside, zero kids won. The machine still wants a dollar.",
            "Kid stuck in the claw machine, {level}. He's waving at people. People are trying to win him.",
        ],
        "disp.massageHog": [
            "Guy in the massage chair near {store} has been in there so long the chair started payin' HIM. He's snorin'. Out loud. Families are walkin' by. Please.",
            "Man in the massage chair near {store} has been there since lunch. He's using the chair's free trial as a lifestyle.",
            "{level}, massage chair: guest has completed the twelve-minute demo nineteen times. He brought a pillow. Ask him to leave.",
            "There's a guy in the massage chair near {store} who took his shoes off. Both shoes. That's a tenant now.",
            "Massage chair hog, {level}. The chair is on 'deep tissue'. He is on 'do not disturb'. Disturb him.",
        ],
        "disp.proposal": [
            "Dude's proposin' at the bottom of the escalator on {level}. He brought a speaker. Slow jams. Loud. People are pilin' up on the escalator like a waterfall of shoppers. Help love along.",
            "Marriage proposal at the bottom of the escalator, {level}. Escalator is backing up. Love is backing up. Please expedite love.",
            "Guy is on one knee at the escalator, {level}. He has been on one knee for six minutes. He is giving a speech. It has chapters.",
            "Proposal in progress, {level}, escalators. Forty people are filming. Nobody can get off the escalator. It's a hostage situation with a ring.",
        ],
        "disp.sampleBandit": [
            "Sample guy's back. Fourth lap at the food court. Toothpick behind his ear like a carpenter. He thinks he's slick. Go show him he's not slick.",
            "Free sample abuse at the food court. One man, every toothpick. Counter says he's been through the line eleven times wearing different hats.",
            "Sample bandit near {store}. He's carrying a tray now. He's not an employee. He's just holding the tray like he works here.",
            "{level}: man is eating every sample at every counter and saying 'mm, interesting' like a food critic. He has paid for nothing.",
            "Food court: guy took the entire sample tray from {store}. He's walking around offering it to people. Our orange chicken. As a host.",
        ],
        "disp.santaBrawl": [
            "Santa just squared up with a dad by {store}. He took the gloves off. Slow. Like a movie. The elves are recording. Get over there.",
            "Santa is fighting a dad near {store}. Santa threw the first punch, allegedly. Children are watching. Childhood is watching.",
            "{level}: fight between Mall Santa and a father of three. The kids are screaming. One of them is cheering. Separate them.",
            "Mall Santa versus a dad, {level}. It started over the naughty list. Santa will not say what's on it. Go.",
            "Santa is in a fight near {store}. Please do not tase Santa in front of the line. Or do. Just not in front of the line.",
        ],
        "disp.kiddieRider": [
            "Grown man on the kiddie car, {level}. Three miles an hour and he's actin' like it's a car chase. He just tried to drift. You can't drift that car. Go.",
            "Grown man on a kiddie ride-on car going through the food court. Top speed is three miles an hour. He's using all of it.",
            "{level}: adult male driving the little red kiddie car through the tables. He's honking. It doesn't have a horn. He's saying honk.",
            "There's a man in his forties on the kiddie car near {store}. Knees at his ears. Knocking over trays. Get him off the car.",
        ],
        "disp.dispute": [
            "Assault report outside {store}, {level}. It's over. Two people, two stories, zero witnesses who'll admit it. Find out who swung.",
            "{store}: man says a woman hit him with a cinnamon roll. Woman says the cinnamon roll hit him. Interview them, figure it out.",
            "Dispute at {store}, {level}. Somebody shoved somebody over the last pair of size twelves. Both say they're the victim. One is lying.",
            "Something happened outside {store}. Two people are pointing at each other and saying the same sentence. Talk to them. Talk to whoever saw it.",
        ],
        "disp.surge": [
            "ALL UNITS! It's goin' crazy out there! Everybody pick a call and RUN! I'm not playin'! I'm standin' up right now!",
            "ALL UNITS. WE'RE SLAMMED. Everything is happening at once. Pick one and run.",
            "ALL UNITS, we're getting buried. I've got calls stacking up like it's Black Friday and it's not even Friday. Go go go.",
            "ALL UNITS: phones are ringing, alarms are going, a man is yelling 'where's security'. That's you. You're security. Move.",
            "ALL UNITS, it's a lot right now. I'm not gonna lie to you. It's a lot. Everybody take a call.",
        ],

        // MARK: night callouts (scary)
        "disp.lightsOut": [
            "Lights are out on {level}. Camera nine shows somebody standin' in the dark. Not movin'. Now he's... waving? Why is he waving.",
            "We just lost the lights on {level}. All of them. Breaker's on that floor. Cameras show someone standing in the dark. Not moving.",
            "{level} is dark. The panel's down there. I keep seeing a shape on camera nine. Then I don't.",
            "Power's out on {level}. Somebody's down there. They were standing still. Now they're standing closer to the camera.",
        ],
        "disp.mannequin": [
            "{level}, by {store}. A mannequin. In the middle of the walkway. Head tilted. I zoomed in on the camera and it... it smiled. Mannequins don't have that face.",
            "There's a mannequin outside {store} on {level}. It was not there at nine. Nobody moved it. It's facing the camera.",
            "{level}, near {store}: a mannequin in the walkway. I looked away and it was... a little closer. Go look at it for me.",
            "Mannequin on {level}. It's in the middle of the concourse. It's turned toward the security office. I didn't turn it.",
        ],
        "disp.restroomCry": [
            "Restroom on {level}. Somebody's cryin' in there. Then they stop. Then somebody whispers 'your turn'. I'm not goin'. You're goin'.",
            "Somebody's crying in the restroom on {level}. The restroom's been closed since eight.",
            "{level} restrooms. I hear crying on the intercom. The cameras in the hallway show nobody going in.",
            "Crying from the restroom on {level}. It's quiet, then it's loud. Check the stalls. All of them.",
        ],

        // MARK: LOCKUP + the parking lot
        "disp.lockup": [
            "It's ten. Mall's closed. Lock every door and sweep the stores I flagged. Nobody spends the night in here but the mannequins.",
            "Ten o'clock. Shutters down on every exit, then check the flagged stores. Last time we missed one, a guy lived in the bed store for a week.",
            "Lockup time. Doors locked, stores swept, lights half off. If you hear something, it's the HVAC. Probably.",
        ],
        "disp.monsterWalk": [
            "Good shift. I opened the doors by the office. Last walk to the cars. Stay together. It's dark out there.",
            "That's a wrap. Doors by the office are open. Walk out to the cars. And hey, if the lot lights flicker, that's normal.",
            "Alright, go home. Doors by the office. Walk to the cars together. Don't run. Running makes things chase you.",
        ],
        "disp.monster": [
            "Units... there's something in the parking lot. It's big. It's not a raccoon. Get to the office or get in the car. NOW.",
            "Camera four. Something just stood up between the cars. It's taller than the cars. Office or the car. Go. GO.",
            "Something's in the lot. It's walking on two legs. Then it isn't. Get inside the security office. Don't stop for anything.",
        ],

        // MARK: incident updates (radio)
        "upd.clawFree": ["Kid is out of the claw machine. Kid wants to go again.", "Claw machine open, kid retrieved. He kept a stuffed banana. Let him."],
        "upd.clawFail": ["Kid got out by himself. Took a prize on the way. The parent is now complaining about you by name.",
                         "Maintenance opened the claw machine. Maintenance would like to know what you do here."],
        "upd.hogNo": ["He said 'five more minutes'. He said that an hour ago.", "He wants to finish the cycle. The cycle restarts itself. He knows that."],
        "upd.hogLeft": ["Massage chair is free. He left a sock. Just the one. It's warm. Don't touch it.", "He's up. He walked off slow, like a man leaving a spa he didn't pay for. Because he didn't."],
        "upd.hogFail": ["He's asleep in the chair now. We're letting him live there. Rent is zero."],
        "upd.proposalYes": ["She said yes. He's crying, she's crying, some lady behind them is crying and I don't think she knows them. Escalator's moving.", "She said yes. Forty people clapped. Now forty people are trying to get down one escalator. Go help with that."],
        "upd.proposalNo": ["She said no. In front of forty phones. Escalator is moving again. He is not.", "She said 'can we talk about this at home'. That's a no. Clear the escalator."],
        "upd.proposalRuined": ["Security tackled a man mid-proposal. We'll be on the news. The good news."],
        "upd.proposalFail": ["Speech is still going. He's on chapter nine. The escalator gave up."],
        "upd.kiddieOff": ["He's off the kiddie car. The kiddie car is fine. He is not fine."],
        "upd.kiddieFail": ["Kiddie car man drove out the door. At three miles an hour. We just watched him."],
        "upd.investigate": [
            "Fight's over. Now figure out who started it. Talk to them, talk to whoever saw it, then ACCUSE somebody.",
            "Everybody's down. Before anybody goes to jail: who swung first? Interviews, witnesses, cameras. Then point.",
            "Okay, it stopped. Both of them say they're innocent. One of them is lying. Find out which.",
        ],
        "upd.caseCold": ["Case went cold. Both of them walked. Nobody's in trouble, which means you are."],
        "upd.solved": ["Case closed. Right guy. Look at you. Little mall Sherlock. Don't let it go to your head.", "Solved. The right one's in cuffs. The other one wants a hug. Don't hug him."],
        "upd.wrongGuy": ["Wrong guy. The real one waved on his way out. He waved.", "You arrested the victim. He's calling his cousin. His cousin is a lawyer. Kind of."],
        "upd.lightsOn": ["Lights are back on {level}. Whatever was standing there is gone.", "Breaker's back. {level} is lit. I'm not gonna tell you what camera nine showed right before."],
        "upd.lightsFail": ["Lights came back on by themselves. That's not how breakers work."],
        "upd.figureRun": ["It's moving. It's running. It's a person. I think it's a person. Get him."],
        "upd.mannequinReveal": ["It's a guy. It's a guy painted like a mannequin. It's an 'art piece'. Arrest the art."],
        "upd.mannequinFail": ["The mannequin's gone. Nobody saw it leave. We're choosing not to think about it."],
        "upd.restroomFail": ["Maintenance found the kid. He'd been hiding since seven. He says you walked right past him. Twice."],
        "upd.restroomFound": ["Found him. It's a kid. Hide and seek since seven. Nobody came looking. Get him to the Info Desk."],
        "upd.allLocked": ["All doors locked. We're sealed in. That's the plan. That's normal.", "Every exit's down. Nobody gets in. Nobody gets out. Fun."],
        "upd.lockupDone": ["Building's locked and swept. Good shift, everybody.", "Lockup done. Doors, stores, all clear. Go home."],
        "upd.lockupFail": ["Ran out of time. Some doors are still open. Somebody's still hiding in a store. Overnight. With the mannequins."],
        "upd.straggler": ["Found one. Walk them out through the office.", "Straggler found. Say goodnight and walk them out."],
        "upd.survived": [
            "The sun's coming up. It's gone. Whatever it was. Clock out. Don't talk about it.",
            "It walked back into the dark. Everybody's alive. Fill out the report. Leave the thing off the report.",
        ],
        "upd.allSafe": ["Everybody's safe. Lock the office door. It's sniffing the glass.", "All units accounted for. It's just standing out there now. Watching. Clock out from inside."],

        // MARK: popups
        "pop.clawFree": ["KID RETRIEVED", "NOT A PRIZE"],
        "pop.hogGone": ["CHAIR LIBERATED"],
        "pop.complaintHog": ["TASED A MAN IN A MASSAGE CHAIR"],
        "pop.saidYes": ["SHE SAID YES"],
        "pop.saidNo": ["SHE SAID NO"],
        "pop.complaintProposal": ["YOU TACKLED A PROPOSAL"],
        "pop.solved": ["CASE SOLVED"],
        "pop.wrongGuy": ["WRONG GUY"],
        "pop.statement": ["STATEMENT TAKEN"],
        "pop.footage": ["FOOTAGE FOUND"],
        "pop.noFootage": ["NO OPEN CASE"],
        "pop.locked": ["LOCKED"],
        "pop.allLocked": ["ALL DOORS LOCKED"],
        "pop.found": ["STRAGGLER FOUND"],
        "pop.clear": ["CLEAR"],
        "pop.lockedIn": ["LOCKED IN OVERNIGHT"],
        "pop.lightsOn": ["LIGHTS ON"],
        "pop.prankster": ["IT'S A PRANK. FOR HIS CHANNEL."],
        "pop.artist": ["PERFORMANCE ARTIST"],
        "pop.safe": ["SAFE"],
        "pop.survived": ["SURVIVED THE NIGHT"],
        "pop.grabbed": ["YOINKED"],

        // MARK: barks (NPC speech bubbles + voice)
        "bark.clawKid": ["I'm the prize!", "Don't push the button! Don't push it!", "It's warm in here.", "I can see my house! No I can't."],
        "bark.clawParent": [
            "Buddy! Buddy, look at me! Do NOT touch the claw!",
            "Excuse me! My son is in your machine! Is that a security thing or a you thing?",
            "He did this at the last arcade. They banned us. Are you gonna ban us?",
        ],
        "bark.hog": ["Oh that's the spot. That's the spot right there. Don't look at me.", "Five more minutes.", "It's doing the thing on my neck right now. Respect the neck.", "I'm in the middle of a cycle, bro.", "This chair understands me."],
        "bark.hogNo": ["Bro. BRO. It's on the lower back right now. You don't interrupt the lower back.", "Can you come back in like twelve minutes? The cycle resets.", "I'm a customer. I'm customering.", "Bro, I'm literally melting. Look at me. I'm soup."],
        "bark.hogLeave": ["Fine. FINE. I'll find another chair.", "My back is gonna remember this.", "I'm leaving a review. On the chair."],
        "bark.proposal": ["And the THIRD time I saw you, at the food court...", "Wait, I have more. I have a lot more.", "Babe. Babe. Let me finish the poem."],
        "bark.proposalYes": ["YES! Oh my god, yes!", "Get up, people are filming! YES!"],
        "bark.proposalNo": ["Can we... talk about this at home?", "I said get UP. Not get down."],
        "bark.sample": ["Mm. Interesting.", "I'm comparing. I'm a comparer.", "Is this the orange chicken from earlier? It's better now.", "These are free. I read the sign."],
        "bark.sampleRun": ["Y'all said FREE! FREE means FREE!", "They said FREE!", "You'll never take the tray!", "Samples are a human right!"],
        "bark.santa": ["I got coal for you AND your whole family!", "Ho ho HOLD ME BACK!", "You're on the list now, pal! The BAD list!", "I do this for the kids! And for nine fifty an hour!"],
        "bark.santaDad": ["You told my kid he's on the naughty list! He's FOUR!", "Take the beard off and say that!", "I'm a paying customer!"],
        "bark.kiddie": ["Get out the WAY! I'm in the zone, bro!", "My knees are in my EARS and I'm still winning!", "BEEP BEEP!", "Move! I don't have brakes! I have feet but I won't use them!", "This is my car now!", "I'm living my dream, officer!"],
        "bark.kiddieBump": ["Sorry! Sorry! Not sorry!", "You were in my lane!"],
        "bark.dispute": ["She started it!", "HE started it!", "I want both of you to know I'm the victim here.", "Ask anybody! Ask that guy! Not that guy."],
        "bark.figure": ["...", "Hehehe.", "Don't look at me."],
        "bark.figureCaught": ["Chat, chat, he got me! He got me! Clip that!", "It's a PRANK! It's a prank! It's for my channel!", "Bro, I have nine hundred subscribers! This was gonna be the one!"],
        "bark.mannequinReveal": ["BOO!", "GOTCHA! Oh, you jumped! You JUMPED!", "AAAH! ...sorry. I've been standing still for four hours. I had to."],
        "bark.mannequinCuff": [
            "Okay, okay. Cuff me. But do it slow. It's part of the piece.",
            "This is called 'Retail'. You just became part of it. You're welcome.",
            "Four hours. Not one person bought me. That's the real crime.",
        ],
        "bark.restroomCry": ["...is anybody there?", "...", "Ready or not... nobody came..."],
        "bark.restroomBoo": ["BOO! ...oh. You're not my brother.", "AAAAH! Wait, you're security? I won!", "I WIN! I've been hiding since SEVEN!"],
        "bark.straggler": [
            "I fell asleep in the bed section. That bed is AMAZING. Is it on sale?",
            "I was in the fitting room since six. I lost track of time and also myself.",
            "Is it closed? It's not closed. Oh, it's closed.",
            "I wasn't hiding. I was resting. On the floor. Behind the display. In the dark.",
            "Please don't tell my wife I was at the mall this long.",
        ],
        "bark.botMonster": [
            "NAH! I'm a mall cop! I got a flashlight and a 2009 hatchback!",
            "That thing is NINE FEET! That's not a fair fight! That's a WEATHER EVENT!",
            "NAH. Nah nah nah. I'm a mall cop! That's a FOREST problem!",
            "I'm not built for this! I'm built for cinnamon rolls!",
            "Run! Don't wait for me! Actually wait for me!",
            "Tell my mom I tased a lot of people!",
            "Nope. I got a fish at home. Who's gonna feed the fish?",
        ],
        "bark.botLock": ["Locking up.", "Shutter's down.", "Door's done. Next."],
        "bark.botSearch": ["Anybody in here? ...Please say no.", "Security! Come out! Or don't. Please don't."],
        "bark.witnessCall": ["I saw the whole thing! Ask me! Somebody ask me!", "Officer! I got it on video! Kind of! It's vertical!"],

        // MARK: statements (INTERVIEW). {name} = the person they blame (event.b)
        "stmt.blame.honest": [
            "{name} swung first. I was holding a smoothie. I'm still holding it. Look.",
            "I said 'excuse me' and {name} took it personal. Then took a swing at me.",
            "{name} came at me over a parking spot. We're INSIDE. There's no parking inside!",
            "I was just standing there. {name} walked up and said 'you know what you did'. I didn't! I still don't!",
        ],
        "stmt.blame.liar": [
            "I didn't touch {name}. I touched the air near {name}. Aggressively. That's different.",
            "{name} started it. With his face. He put his face where my hand was going.",
            "Look, {name} looked at me like he knew my business. I don't let people know my business.",
            "I was defending myself. Preemptively. From {name}. Before he could do anything.",
        ],
        "stmt.santa.honest": ["That man came at Santa. In front of the children. {name} has a coal-shaped future.", "I asked his kid what he wanted. {name} said 'not you'. Then he swung on me."],
        "stmt.santa.liar": ["Santa didn't hit anybody. Santa's hand slipped. Into {name}. Several times.", "{name} sat on my lap uninvited. That's assault. On Santa."],
        "stmt.dad.honest": ["Santa told my kid he was on the naughty list! He's four! Then he hit me! SANTA hit me!", "I just asked for a photo. {name} said 'photos are extra' and punched me."],
        "stmt.dad.liar": ["{name} looked at me funny. Under the beard. I could tell.", "I didn't start anything. I finished something {name} was about to start."],
        "stmt.hog.1": ["Officer, with respect, I'm in the middle of a cycle.", "Do you know what this chair costs? Neither do I. That's why I'm in it."],
        "stmt.hog.2": ["You're gonna make me get up? During shiatsu? That's crazy.", "Okay. Two more cycles. Then I'm out. Then one more."],
        "stmt.hog.3": ["Fine. I'm going. My lower back will remember your face.", "Alright, I'm up. I'm up. My legs are asleep. You made my legs sleep."],
        "stmt.proposal": ["Okay okay. Babe. Short version. Will you marry me?", "Right, he's wrapping up. Sorry. He practiced in the car for an hour."],

        // MARK: witness + CCTV clues. {name} = the person the clue is about (event.b; 0 = vague)
        "clue.aggressor": [
            "{name} threw the first one. Then the second one. I counted.",
            "It was {name}. Walked right up and swung. Didn't even put his drink down.",
            "Oh, {name} started it. I got it on my phone. It's vertical, but it's there.",
            "{name}. A hundred percent. He was doing the little bounce before. You know the little bounce.",
        ],
        "clue.victim": [
            "{name} was just trying to leave. Kept saying 'bro' like a white flag.",
            "{name} didn't want any of it. Got hit and looked shocked. Like, genuinely shocked.",
            "I watched {name} back up like three times. The other one kept coming.",
        ],
        "clue.vague": [
            "It was a guy. With arms. Both arms, actually.",
            "I only looked up after. I was on the phone with my mom. She says hi.",
            "There was yelling, then more yelling, then a pretzel went flying. That's all I got.",
        ],
        "clue.cctv": [
            "Camera six: {name} swings first. Then does a little celebration. Then swings again.",
            "Footage is clear. {name} starts it at 21:04. Frame by frame. No doubt.",
            "Rewound it twice. {name} throws first. The other guy was holding a phone and a pretzel.",
        ],

        // MARK: interview questions (HUD chips q.0 ... q.2) + answers
        "q.0": ["WHERE WERE YOU?"],
        "q.1": ["WHO STARTED IT?"],
        "q.2": ["WHAT HAPPENED?"],
        "q.where.honest": ["Right here. Waiting for my wife outside the shoe store. Forty minutes. I'm still waiting.", "Getting a pretzel. Then I was getting hit. In that order."],
        "q.where.liar": ["Where was I? Where were YOU? ...Okay, I was here. But like, peacefully.", "Nowhere. I was nowhere. Then I was here. Briefly. Not near {name}."],
        "q.where.witness": ["On the bench. I sit here every day. I see everything. Nobody asks.", "In line for lemonade. Best seat in the house."],
        "q.who.honest": ["{name}. You can ask anyone. Ask HIM, even. He'll lie, but ask him.", "{name}. I didn't even see it coming. That's how you know."],
        "q.who.liar": ["{name}. Obviously. Look at him. Look at his shoes.", "Honestly? It's hard to say who. But it was {name}."],
        "q.who.witness": ["{name}. That one. I'd know that walk anywhere.", "If I had to bet money? {name}. And I don't bet money. I bet scratchers."],
        "q.why.honest": ["I have no idea. I said 'nice shoes'. I meant it nicely.", "He thought I cut the line. There's no line. It's a hallway."],
        "q.why.liar": ["He disrespected me. Not with words. With energy.", "You ever just know somebody's about to say something? I knew."],
        "q.why.witness": ["Something about a parking spot. Inside. I don't get it either.", "One of them said 'say that again'. The other one said it again."],
    ]
}
