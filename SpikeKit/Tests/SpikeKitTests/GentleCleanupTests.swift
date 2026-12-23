import XCTest
@testable import SpikeKit

/// Kirinki's gentle clean-up (beta 31).
final class GentleCleanupTests: XCTestCase {
    private func clean(_ text: String) -> String { GentleCleanup.clean(text).text }

    /// Kirinki's own clean-up model wanted words out of most of these. None may go.
    func test_whatWasMeant_stays() {
        for line in [
            "Try it, it works!", "Try it it works!", "La La Land was so good.", "Ha ha ha ha, no way.",
            "Come on, come on, we're gonna be late.", "No, no, no, that's not what I said.", "I love you, I love you so much.",
            "I love you I love you so much.", "No, I mean it. Can you translate this to Spanish for me?", "Very, very good.",
            "Knock knock, who's there?", "Bye bye, talk to you later.",
            "Truly, truly, I say to you, unless one is born again he cannot see the kingdom of God.",
            "Holy, holy, holy is the Lord God Almighty.", "Wait, no way, are you serious?", "Wait for me, I'm almost there.",
            "Actually, I'm already home.", "Sorry, I fell asleep.", "I'm gonna grab food, wanna come or nah? Like, I don't know, you know?",
            "I was like, no way, and she was like, yeah way.", "I think that that is fine.", "She had had enough.", "It is what it is.",
            "I do, I do.", "The more the better.", "So do I, I love it.", "Plan A, a cheaper one.", "One two, one two three.", "He can can it.",
            "At the end of the day, at the end of the week.", "Yeah, I dunno, I kinda feel like we should stay home. It ain't worth the drive.",
        ] { XCTAssertEqual(clean(line), line) }
    }

    /// The review's sentences (2026-12-19): the first version took words out of most of them.
    func test_whatOnlyLooksLikeAStutterOrATakeBack_stays() {
        for line in [
            "Where are you, are you home yet?", "how are you are you feeling better", "What time is it is it late?", "how is she is she okay",
            "I've told you over and over and over.", "He's a friend of a friend of a friend.", "They won back to back to back championships.",
            "I need this and this and this.", "I know I know I was late", "I love you I love you I really do", "I'm sorry I'm sorry I'm sorry",
            "So do I I love it.", "neither do I I hate it", "It was just my mom and I, I think.", "It was just my mom and I I think",
            "I love the beach, I mean, the water is so clear.", "I like my job. I mean my boss is great.",
            "I lost my phone. Wait, my phone is right here.", "I can't find my keys. Wait, my keys are in the car.",
            "I'll call you at lunch. Sorry, at the dentist right now.", "Did you feed the dog? Wait, the cat is missing.",
            "She's at the hospital, I mean, the doctor said she's fine.", "Call me at five. Sorry, at the gym.",
            "someone to talk to to feel better", "that's what it's for for now", "He's a good guy, I mean, a good friend.",
            "I have two dogs, I mean, two cats.", "Hold the door, wait, the elevator.", "It's on the second, sorry, the second floor.",
            "I'm at the store, wait, the store is closed.", "the more I know the more I know I don't know", "I think I think too much.",
            "Don't buy the dog, sorry, the cat food.",
        ] { XCTAssertEqual(clean(line), line) }
    }

    /// The second review's (2026-12-19): numbers and dates can start a new thought too.
    func test_aNewThought_isNeverTakenForATakeBack() {
        for line in [
            "See you on Friday. Wait, on Saturday we have church.", "I can come at five. Sorry, at six I have work.",
            "We read chapter five. Wait, chapter six is next week.", "I enjoyed every second, I mean, every one of them was great.",
            "She's the one, I mean, the first time I saw her, I knew.", "See you on Friday, sorry, on Saturday we have church.",
            "It's in June, I mean in July.", "Meet at five, wait, at six.", "I have one, sorry, one second.", "in May, sorry, in March we moved",
            "He lives on Third. Sorry, on Fourth street.", "The party is on Saturday, sorry, on Sunday, I can't.",
            // Words, not numbers: never.
            "I'm on my way, sorry, my bad.", "I missed my turn, sorry, my bad.", "I broke my phone, sorry, my mistake.",
            "We can't go to the party, sorry, the kids.", "Send it to Mark, wait, no, to Luis.", "I have two dogs, sorry, two cats.",
        ] { XCTAssertEqual(clean(line), line) }
    }

    func test_whatEndsItsOwnClause_isNoStutter() {
        for line in [
            "I told you, didn't I, I said it would rain.", "She's cute isn't she she looks like you?", "who's she she looks familiar",
            "who're they they look lost", "You can come if you want to, if you want to stay, that's fine, too.",
            "You're not mad, are you, are you sure?", "Who is he, who is he with?", "Where are they, where are they going?",
            "You and I, you and I are the same.", "Nor I, I guess.", "two and two and one is five", "a hundred and a hundred and fifty",
            "She said um a lot.", "Uh uh, I'm not going.",
        ] { XCTAssertEqual(clean(line), line) }
    }

    /// Take-backs that don't start over stay as said: half of them can't be told from a new thought.
    func test_takeBacksThatDontStartOver_stay() {
        for line in [
            "I'll be there at seven, actually eight thirty.", "Let's meet on Monday, I mean Tuesday, at the church.",
            "Can you get me two, no, three tacos?", "I was late, sorry, I was stuck in traffic.", "I said sorry, I said it twice.",
            "Do you want the red one, no, the blue one is better.", "It's fun, I mean, it's great.", "We need milk, sorry, we need eggs.",
            "It's not the dog, sorry, the cat did it.",
        ] { XCTAssertEqual(clean(line), line) }
    }

    func test_umsGo_answersStay() {
        XCTAssertEqual(clean("Uh, I think, um, we should leave at five."), "I think, we should leave at five.")
        XCTAssertEqual(clean("Hmm, okay, so, uh, what time is it?"), "Hmm, okay, so, what time is it?")
        XCTAssertEqual(clean("We need eggs, milk, uh, and bread."), "We need eggs, milk, and bread.")
        for line in ["Uh huh, sounds good.", "Uh huh?", "Uh uh.", "Uh oh.", "uh oh we're late", "Um.", "Uh-huh.", "Um hmm.", "Um hmm, sounds good.",
                     "Eh, it was okay.", "Eh it's fine", "Em, come here.", "He said eh."] { XCTAssertEqual(clean(line), line) }
        XCTAssertEqual(clean("Uhh, ummm, okay."), "Okay.")
        // The sentence in Kirinki's own announcement, as said and as Kirinki heard it. "Seven, actually, eight thirty" stays.
        XCTAssertEqual(clean("Um, let's move the, uh, the demo to Thursday at seven, actually, eight thirty."),
                       "Let's move the demo to Thursday at seven, actually, eight thirty.")
        XCTAssertEqual(clean("Let's move the ah, the demo to Thursday at seven, actually, eight thirty."),
                       "Let's move the demo to Thursday at seven, actually, eight thirty.")
        for line in ["Ah, I see.", "Oh, ah, okay.", "He goes ah and then leaves."] { XCTAssertEqual(clean(line), line) }
        XCTAssertEqual(clean("Um, uh huh, I know."), "Uh huh, I know.")
    }

    func test_stuttersGo() {
        for (said, typed) in [
            ("Is the the meeting still on?", "Is the meeting still on?"),
            ("I I don't know if if it works.", "I don't know if it works."),
            ("I I I don't know.", "I don't know."),
            ("And and then we left.", "And then we left."),
            ("I think we, we need to talk about this.", "I think we need to talk about this."),
            ("I was gonna, I was gonna text you but my phone died.", "I was gonna text you but my phone died."),
            ("Let's go to the, um, to the store after church.", "Let's go to the store after church."),
            ("Can you, can you send me that?", "Can you send me that?"),
            ("Did you did you feed the dog?", "Did you feed the dog?"),
            ("He said he, he said he was coming.", "He said he was coming."),
            ("Is it is it hard?", "Is it hard?"),
            ("And can you can you send me that?", "And can you send me that?"),
            ("It's it's fine.", "It's fine."),
            ("What I want to, what I want to do is sleep.", "What I want to do is sleep."),
        ] { XCTAssertEqual(clean(said), typed) }
    }

    func test_takeBacksThatStartOver_keepTheSecondTry() {
        for (said, typed) in [
            ("It's this Saturday, starting at nine, sorry, starting at ten.", "It's this Saturday, starting at ten."),
            ("Review is November second, sorry, November third.", "Review is November third."),
            ("school trip november second. Sorry, november third because Monday's a holiday", "school trip november third because Monday's a holiday"),
            ("Upgrade it to node twenty, sorry, node twenty two.", "Upgrade it to node twenty two."),
            ("This started in build four point two, wait, no, four point three when we added it.", "This started in build four point three when we added it."),
            ("Read Psalm twenty three, sorry, Psalm twenty four tonight.", "Read Psalm twenty four tonight."),
            ("I'll be there by six, sorry, by seven at the latest.", "I'll be there by seven at the latest."),
            ("I was the first, sorry, the second in line.", "I was the second in line."),
            ("Meet me at five, sorry, at five thirty.", "Meet me at five thirty."),
            ("Starting at 9, sorry, starting at 10 at the garden.", "Starting at 10 at the garden."),
        ] { XCTAssertEqual(clean(said), typed) }
    }

    func test_neverAddsOrChangesAWord() {
        let said = "Um, so, I I was gonna, I was gonna say, meet at nine, sorry, at ten, uh, by the the church, okay?"
        let typed = clean(said)
        XCTAssertEqual(typed, "So, I was gonna say, meet at ten, by the church, okay?")
        func words(_ text: String) -> [String] { text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init) }
        var left = words(said)[...]
        for word in words(typed) {
            guard let at = left.firstIndex(of: word) else { return XCTFail("\(word) wasn't said there") }
            left = left[(at + 1)...]
        }
    }

    func test_countsWhatWent() {
        let result = GentleCleanup.clean("Um, the the shop opens, uh, at nine, sorry, at ten.")
        XCTAssertEqual([result.hesitations, result.stutters, result.takeBacks], [2, 1, 1])
        XCTAssertTrue(result.changed)
        XCTAssertFalse(GentleCleanup.clean("See you at ten.").changed)
        XCTAssertEqual(clean(""), "")
        XCTAssertEqual(clean("  "), "  ")
    }
}
