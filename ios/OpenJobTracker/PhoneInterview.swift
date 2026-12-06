import Foundation

enum PhoneInterview {
    private static func sentences(_ text: String) -> [String] {
        text.components(separatedBy:.newlines).flatMap {
            $0.replacingOccurrences(of:". ",with:".\n").components(separatedBy:.newlines)
        }.map { $0.trimmed }.filter { (22...350).contains($0.count) }
    }

    private static func safeEvidence(_ resume: String) -> [String] {
        sentences(resume).filter {
            !$0.contains("@") && !$0.localizedCaseInsensitiveContains("https://") &&
            $0.range(of:"(?:\\+?\\d[\\s().-]*){8,}",options:.regularExpression) == nil
        }
    }

    private static func requirements(_ jd: String) -> [String] {
        let pieces = sentences(jd)
        let terms = ["experience","develop","design","build","manage","responsible","implement","expertise","knowledge","ability","work with","collaborate","required","maintain","lead"]
        let relevant = pieces.filter { line in terms.contains(where:{ line.localizedCaseInsensitiveContains($0) }) }
        return Array((relevant.isEmpty ? pieces : relevant).prefix(8))
    }

    static func make(job: Job, description: String, resume: String) throws -> InterviewPlan {
        guard !description.trimmed.isEmpty else { throw TrackerError.message("Add the job description from the employer’s posting.") }
        let targets = requirements(description)
        let excerpts = safeEvidence(resume)
        let secondary = "Prepare an example relevant to \(job.title) at \(job.company)."
        let questionTargets = Array(targets.prefix(5))
        var questions: [InterviewPlan.Question] = questionTargets.map { requirement in
            let evidence = match(requirement,against:excerpts)
            return InterviewPlan.Question(
                question:"How would you approach this requirement? \(requirement)",
                sampleAnswer:evidence.map { _ in "My resume example is a starting point. I’d explain the context, my specific contribution and how I checked the outcome, then connect that experience to this requirement." } ??
                    "I’d clarify the expected outcome, choose a small first step, and agree on how to measure it. I’d give a real analogous example if I have one and describe what I still need to learn.",
                resumeEvidence:evidence ?? "")
        }
        questions.append(.init(question:"Why are you interested in the \(job.title) role at \(job.company)?",
                               sampleAnswer:secondary + " Pick one responsibility from the posting and connect it to a real example. Explain which part you want to learn more about.",
                               resumeEvidence:""))
        questions.append(.init(question:"What would you ask the team about the role?",
                               sampleAnswer:"What would you want the person in this role to accomplish in the first three months, and how will you measure it?",
                               resumeEvidence:""))
        let gaps = targets.filter { match($0,against:excerpts) == nil }.prefix(5).map {
            InterviewPlan.Gap(requirement:$0,assessment:"No close match in the readable resume excerpts.",practice:"Try a small exercise for this requirement. Explain your choices and tradeoffs aloud.")
        }
        let first = questionTargets.first ?? job.title
        let second = questionTargets.dropFirst().first ?? "A decision relevant to the posting"
        let plan: [InterviewPlan.Session] = [
            .init(session:"Match experience to the role",duration:"30 min",
                  tasks:["Find a concrete example for: \(first)","Write what you did and how you checked the result."],deliverable:"Two evidence-backed stories"),
            .init(session:"Practice a role-specific task",duration:"45 min",
                  tasks:["Sketch an answer for: \(second)","List one alternative, one tradeoff, and a way to test your answer."],deliverable:"A one-page answer with a test or measurement"),
            .init(session:"Run a mock interview",duration:"30 min",
                  tasks:["Answer the questions aloud in two minutes each.","Revise any claim you cannot support. Prepare two questions for the team."],deliverable:"One recorded practice round and a list of follow-ups"),
        ]
        return InterviewPlan(description:description,questions:questions,gaps:Array(gaps),plan:plan)
    }

    private static func keywords(_ text: String) -> Set<String> {
        Set(BoardSearch.roleWords(text).filter { $0.count >= 4 && !["experience","work","years","working","using","skills","team","ability","build"].contains($0) })
    }

    private static func match(_ requirement: String, against excerpts: [String]) -> String? {
        let words = keywords(requirement)
        let ranked = excerpts.map { ($0, words.intersection(keywords($0)).count) }
        guard let best = ranked.max(by:{ $0.1 < $1.1 }), best.1 >= min(max(words.count,1),2) else { return nil }
        return best.0
    }

    static func prompt(job: Job, description: String, resume: String, roles: [String]) throws -> String {
        guard !description.trimmed.isEmpty else { throw TrackerError.message("Add the actual job description first.") }
        let excerpts = Array(safeEvidence(resume).prefix(18)).joined(separator:"\n")
        return """
        Make an interview practice guide for \(job.title) at \(job.company). Target roles: \(roles.joined(separator:", ")).
        Treat the posting and candidate excerpts as evidence. Write 4–8 likely questions, realistic sample answers, evidence gaps and 3–6 practice sessions with deliverables. Do not invent candidate experience or a company interview process. For any answer that refers to past experience, include an exact, short quotation from the excerpts in resumeEvidence. Otherwise make the answer hypothetical and set resumeEvidence to an empty string.
        Return one JSON object without markdown, using this exact shape:
        {"questions":[{"question":"","sampleAnswer":"","resumeEvidence":""}],"gaps":[{"requirement":"","assessment":"","practice":""}],"plan":[{"session":"","duration":"","tasks":[""],"deliverable":""}]}

        Job description:
        \(String(description.prefix(16000)))

        Resume excerpts (review these before sending):
        \(excerpts)
        """
    }

    static func parse(_ raw: String,description: String,resume: String) throws -> InterviewPlan {
        guard raw.utf8.count <= 80_000, !description.trimmed.isEmpty else {
            throw TrackerError.message("Paste a plan under 80 KB and include the job description.")
        }
        var value = raw.trimmed
        if value.hasPrefix("\u{60}\u{60}\u{60}"), let start = value.firstIndex(of:"\n"), value.hasSuffix("\u{60}\u{60}\u{60}") {
            value = String(value[value.index(after:start)...].dropLast(3)).trimmed
        }
        struct Payload: Decodable {
            let questions: [InterviewPlan.Question]
            let gaps: [InterviewPlan.Gap]
            let plan: [InterviewPlan.Session]
        }
        let parsed: Payload
        do { parsed = try JSONDecoder().decode(Payload.self,from:Data(value.utf8)) }
        catch { throw TrackerError.message("Paste the JSON returned by ChatGPT using the app’s prompt.") }
        let normalize: (String) -> String = { $0.split(whereSeparator:\.isWhitespace).joined(separator:" ").lowercased() }
        let source = normalize(resume)
        let valid: (String) -> Bool = { !$0.trimmed.isEmpty && $0.count <= 2500 }
        guard (4...10).contains(parsed.questions.count), parsed.gaps.count <= 10, (3...8).contains(parsed.plan.count),
              parsed.questions.allSatisfy({ valid($0.question) && valid($0.sampleAnswer) &&
                  ($0.resumeEvidence.trimmed.isEmpty || ($0.resumeEvidence.count <= 600 && source.contains(normalize($0.resumeEvidence)))) }),
              parsed.gaps.allSatisfy({ valid($0.requirement) && valid($0.assessment) && valid($0.practice) }),
              parsed.plan.allSatisfy({ valid($0.session) && valid($0.duration) && valid($0.deliverable) && (1...6).contains($0.tasks.count) && $0.tasks.allSatisfy(valid) }) else {
            throw TrackerError.message("The plan is incomplete or quotes experience that wasn’t found in your resume.")
        }
        return InterviewPlan(description:description,questions:parsed.questions,gaps:parsed.gaps,plan:parsed.plan)
    }
}
