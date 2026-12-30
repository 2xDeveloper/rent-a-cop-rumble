import Foundation

// Lines for combat: pop.* for strikes/KOs/subs/shots, bark.cb* for grapple + taser + pistol reactions.
// Merged into Lines.table (see Lines.swift). Keys must be unique across all Lines tables (the award.* titles are in
// LinesHUD.swift).

extension Lines {
    static let combatTable: [String: [String]] = [
        // popups
        "pop.knockout": ["KNOCKOUT", "LIGHTS OUT", "OUT COLD", "GOODNIGHT"],
        "pop.bounced": ["BOUNCED OFF", "THAT DID NOTHING", "WRONG WEIGHT CLASS"],
        "pop.chokeOut": ["CHOKED OUT", "NAP TIME", "ASLEEP. LEGALLY."],
        "pop.parry": ["PARRIED", "READ HIM", "NOT TODAY"],
        "pop.trainingRound": ["TRAINING ROUND", "NON-LETHAL. VERY RUDE.", "BEANBAG'D"],
        "pop.shotCoworker": ["YOU HIT A COWORKER", "HR WANTS A WORD", "WRONG UNIFORM"],
        "pop.shotInnocent": ["YOU HIT A SHOPPER", "HE WAS BUYING SOCKS", "THAT'S A CUSTOMER"],
        "pop.excessiveForce": ["EXCESSIVE FORCE", "A BIT MUCH", "TOO MUCH PAPERWORK"],
        "pop.takedown": ["TAKEDOWN", "DOUBLE LEG", "GROUNDED"],
        // barks
        "bark.cbReversal": ["I wrestled in high school.", "Wrong position, buddy.", "I watch a lot of wrestling.",
                            "You left your arm out.", "This is my mat now."],
        "bark.cbFumble": ["It's slippery.", "That's mine. Hold on.", "Nobody saw that.", "Five second rule.",
                          "It came out of the holster by itself."],
        "bark.cbSprawl": ["Nope.", "Not the legs.", "Nice try, rookie.", "I've dodged better."],
        "bark.cbShot": ["It's a TRAINING round?", "That's going to leave a mark.", "I came here for a pretzel.",
                        "I'm leaving a review."],
        "bark.cbTased": ["AAAAAGH", "WHY IS IT STILL GOING", "I can taste the color blue.", "OKAY OKAY OKAY"],
        "bark.cbBlocked": ["Hands up, rookie.", "That's it?", "My grandma hits harder.", "Tickles."],
        "bark.cbWakeUp": ["Did I win?", "What day is it?", "I had a dream about pretzels.", "Five more minutes."],
    ]
}
