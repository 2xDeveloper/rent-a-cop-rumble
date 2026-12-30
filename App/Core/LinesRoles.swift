import Foundation

// Lines for roles + lobby: disp.assigned, disp.backup, extra radio hints for newbies. Merged into Lines.table (see
// Lines.swift). Keys must be unique across all Lines tables.
// Placeholders: {name} = the assignee's gamer tag (HUD fills it), {store} / {level} = the incident's place.
//   disp.assigned   radio line of the `.assigned` event (GameEvent.text) when the SUPERVISOR assigns a callout
//   disp.backup     radio line of the `.backupCall` event (GameEvent.text)
//   pop.assigned    points popup for resolving a callout the supervisor assigned to you (+Tune.assignBonus)
//   hint.newbie     extra radio hints for NEWBIES (RolePerks.extraHints), any order
//   lobby.*         lobby texts: picks the host had to change, version mismatch

extension Lines {
    static let rolesTable: [String: [String]] = [
        "disp.assigned": [
            "{name}, the supervisor says this one's yours. He said it like a threat.",
            "Assigning {name}. Supervisor's orders. He has a clipboard now, so it's official.",
            "{name}, you're up. The supervisor pointed at you and walked away.",
            "{name}, that callout is yours. Supervisor says 'no pressure'. There is pressure.",
        ],
        "disp.backup": [
            "Supervisor requesting backup. All units. He used the serious voice.",
            "Backup requested at {store}. Supervisor says 'now', then 'please', then 'now'.",
            "All units, the supervisor needs backup. Repeat, the supervisor needs an adult.",
            "Backup call on {level}. Supervisor is 'handling it'. He is not handling it.",
        ],
        "pop.assigned": ["ASSIGNED: DONE", "SUPERVISOR APPROVES", "AS ORDERED"],
        "hint.newbie": [
            "Newbie tip: the taser has two cartridges. Then it's a flashlight that clicks.",
            "Newbie tip: push the stick all the way to sprint. You're faster than the supervisor. Don't tell him.",
            "Newbie tip: cuff people when they're down. Standing people disagree with cuffs.",
            "Newbie tip: if you drop the taser, PICK UP. Everyone saw. Keep going.",
            "Newbie tip: the radio list has the callouts. The glowing line on the floor goes there. You go there.",
            "Newbie tip: the supervisor can assign you callouts. Pretend you were already on your way.",
        ],
        "lobby.charTaken": [
            "Someone already has that guard.",
            "That guard is taken. You got the next one.",
        ],
        "lobby.roleTaken": [
            "That role is taken. Welcome back, newbie.",
            "Only one of those per shift. You're a newbie.",
        ],
        "lobby.update": [
            "Different app versions. UPDATE THE APP on both phones.",
        ],
    ]
}
