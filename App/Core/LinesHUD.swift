import Foundation

// Lines for the HUD: ui.* (tips, role blurbs, panel labels) and award.* titles for the stats. Merged into Lines.table
// (see Lines.swift). Keys must be unique across all Lines tables.
// hud.hint.<IncKind>: the NEWBIE's extra radio hint (what to press, in order). hud.role.<GuardRole> / hud.char.<GuardCharacter>:
// one-liners on the lobby / customize cards. Few words: they sit under big titles.

extension Lines {
    static let hudTable: [String: [String]] = [
        // newbie radio hints (one line, the buttons in CAPS)
        "hud.hint.shoplifter": ["Get close. He runs. Sprint, TACKLE, CUFF."],
        "hud.hint.pickpocket": ["Walk the crowd. The marked one: TACKLE, CUFF."],
        "hud.hint.fight": ["Walk in. Hit the GLOWING move. CUFF who's down."],
        "hud.hint.tagger": ["Catch him first. Then SCRUB the wall."],
        "hud.hint.smasher": ["He's busy. Walk up. Hit him. CUFF."],
        "hud.hint.angryGuest": ["She slaps back. TASER works. So does patience."],
        "hud.hint.fountainGuy": ["Get him out of the water. Then CUFF. Gently-ish."],
        "hud.hint.lostKid": ["Tap HELP. Walk the kid to the Info Desk."],
        "hud.hint.raccoon": ["Catch it. Throw it in a trash can."],
        "hud.hint.mascot": ["Big hot dog. TACKLE low. CUFF the bun."],
        "hud.hint.skaters": ["Knock them off the boards. Then CUFF."],
        "hud.hint.influencer": ["Walk up. Knock the ring light over. CUFF."],
        "hud.hint.lotionGuy": ["Stop the lotion guy. CUFF. Don't buy any."],
        "hud.hint.spill": ["Walk, don't run. Tap MOP."],
        "hud.hint.broken": ["Tap FIX. Stand still till it's done."],
        "hud.hint.clawKid": ["Tap FIX on the machine. Don't punch the claw."],
        "hud.hint.massageHog": ["INTERVIEW him. Ask nicely. Three times."],
        "hud.hint.proposal": ["Don't tackle them. INTERVIEW. Let them finish."],
        "hud.hint.sampleBandit": ["He bolts. Sprint, TACKLE, CUFF."],
        "hud.hint.santaBrawl": ["Break it up. Then INTERVIEW everyone."],
        "hud.hint.kiddieRider": ["Sprint at the car. TACKLE him off. CUFF."],
        "hud.hint.dispute": ["INTERVIEW both. Ask witnesses. Then ACCUSE."],
        "hud.hint.lightsOut": ["Find the breaker panel. Tap FIX. Don't look behind you."],
        "hud.hint.mannequin": ["It moves when you look away. Walk up. CUFF."],
        "hud.hint.restroomCry": ["Go in. Tap HELP. Walk them to the Info Desk."],
        "hud.hint.lockup": ["LOCK every exit. SEARCH the flagged stores."],
        "hud.hint.monster": ["RUN. Security office or the patrol car."],

        // lobby / customize cards
        "hud.role.supervisor": ["Assigns calls. Pistol. Backup."],
        "hud.role.detective": ["Spots lies. Fast interviews. Pistol."],
        "hud.role.newbie": ["Taser only. Fast. Drops things."],
        "hud.char.terry": ["Six foot six. Gentle. Mostly."],
        "hud.char.luke": ["Zero urgency. Great hair."],
        "hud.char.deb": ["Sees all. Writes it down."],
        "hud.char.nacho": ["28 years. Zero promotions."],
    ]
}
