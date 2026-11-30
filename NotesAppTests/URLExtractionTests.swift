import XCTest
@testable import NotesApp
import Foundation

@MainActor
class URLExtractionTests: XCTestCase {
    
    // Expected results
    let expectedResults: [Int: (title: String, description: String, tags: [String])] = [
        1: ("NeuralForecast", "A comprehensive collection of neural forecasting models focusing on performance, usability, and scalability. Includes popular architectures such as RNNs, LSTMs, Transformers, and TimeLLM for time-series forecasting.", ["time-series", "forecasting", "deep-learning", "transformers", "neural-networks", "python"]),
        2: ("Tiny Recursive Models (TRM)", "A lightweight implementation of the TRM (Tiny Recursive Model) architecture based on the research paper \"Tiny Recursive Models\" (arXiv:2510.04871v1).", ["machine-learning", "deep-learning", "transformers", "research", "recursive-models"]),
        3: ("Granite Docling 258M WebGPU", "A Hugging Face Space by IBM Granite that converts document images into HTML using 🤗 Transformers.js. Runs directly in the browser with WebGPU acceleration.", ["document-processing", "transformers", "webgpu", "ocr", "html", "huggingface"]),
        4: ("Enterprise Deep Research", "A Salesforce AI Research project focused on building deep research assistants that can reason over enterprise data. Combines LLMs, retrieval systems, and structured reasoning.", ["enterprise-ai", "llm", "retrieval-augmented-generation", "deep-research", "salesforce"]),
        5: ("Open Agent Builder", "An open-source framework to design, compose, and deploy AI agents powered by Firecrawl. Allows building autonomous or semi-autonomous systems using modular blocks.", ["ai-agents", "open-source", "automation", "firecrawl", "llm"]),
        6: ("Efficient Memory in Long Context Transformers", "A research paper exploring methods for improving memory and efficiency in handling long sequences with transformer architectures.", ["transformers", "memory", "long-context", "ai-research", "nlp"]),
        7: ("Adaptive Fine-Tuning Strategies for Large Language Models", "Recent research published on Hugging Face Papers discussing methods to fine-tune LLMs efficiently across diverse tasks and data domains.", ["fine-tuning", "large-language-models", "huggingface", "optimization", "ai-research"]),
        8: ("LEANN (Lightweight Efficient Attention Neural Network)", "A GitHub project introducing LEANN — a lightweight attention-based neural network designed for efficiency in edge and resource-constrained environments.", ["attention-models", "lightweight-ai", "edge-ai", "neural-networks", "efficiency"])
    ]
    
    func testURLExtraction() async throws {
        // Read URLs from TODO.md
        let testBundle = Bundle(for: type(of: self))
        guard let projectRoot = testBundle.bundlePath.components(separatedBy: "/").dropLast(3).joined(separator: "/").isEmpty ? nil : URL(fileURLWithPath: "/" + testBundle.bundlePath.components(separatedBy: "/").dropLast(3).joined(separator: "/")) else {
            XCTFail("Could not find project root")
            return
        }
        
        let todoPath = projectRoot.appendingPathComponent("TODO.md")
        guard let todoContent = try? String(contentsOf: todoPath, encoding: .utf8) else {
            XCTFail("Could not read TODO.md")
            return
        }
        
        // Parse URLs
        let lines = todoContent.components(separatedBy: .newlines)
        var urls: [(Int, URL)] = []
        
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || !trimmed.hasPrefix("(") { continue }
            
            if let numberRange = trimmed.range(of: #"\(\d+\)"#, options: .regularExpression),
               let urlRange = trimmed.range(of: #"https?://[^\s]+"#, options: .regularExpression) {
                let numberString = String(trimmed[numberRange])
                    .replacingOccurrences(of: "(", with: "")
                    .replacingOccurrences(of: ")", with: "")
                
                if let number = Int(numberString),
                   let urlString = String(trimmed[urlRange]).trimmingCharacters(in: .whitespaces),
                   let url = URL(string: urlString) {
                    urls.append((number, url))
                }
            }
        }
        
        XCTAssertFalse(urls.isEmpty, "No URLs found in TODO.md")
        
        // Check if LLM is loaded
        let llmManager = LLMManager.shared
        guard llmManager.isModelLoaded else {
            XCTFail("LLM model is not loaded. Please load a model in the app first.")
            return
        }
        
        // Test each URL
        for (number, url) in urls {
            print("\n📋 Testing \(number): \(url.absoluteString)")
            
            // Extract content
            let contentExtractor = URLContentExtractor.shared
            let result = try await contentExtractor.extractContentWithMetadata(from: url)
            
            // Analyze with LLMManager
            let analysis = try await llmManager.analyzeContent(result.content, metadata: result.metadata)
            
            // Compare with expected
            if let expected = expectedResults[number] {
                print("   Expected Title: \(expected.title)")
                print("   Actual Title: \(analysis.title)")
                print("   Expected Tags: \(expected.tags.joined(separator: ", "))")
                print("   Actual Tags: \(analysis.tags.joined(separator: ", "))")
                print("   Actual Category: \(analysis.category ?? "N/A")")
                print("   Actual WhatIsIt: \(analysis.whatIsIt ?? "N/A")")
                print("   Actual WhyAdvantageous: \(analysis.whyAdvantageous ?? "N/A")")
                
                // Check title match
                let actualTitle = analysis.title
                XCTAssertTrue(actualTitle.lowercased().contains(expected.title.lowercased()) || expected.title.lowercased().contains(actualTitle.lowercased()),
                            "Title mismatch for URL \(number)")
                
                // Check tags (at least 3 should match)
                let expectedTagsSet = Set(expected.tags.map { $0.lowercased() })
                let actualTagsSet = Set(analysis.tags.map { $0.lowercased() })
                let commonTags = expectedTagsSet.intersection(actualTagsSet)
                XCTAssertGreaterThanOrEqual(commonTags.count, 3, "Not enough tag matches for URL \(number)")
            }
        }
    }
}
