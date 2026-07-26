//
//  SupabaseClientProvider.swift
//  StudyLapse
//

import Foundation
import Supabase

enum SupabaseClientProvider {
    static let url = URL(string: "https://scshblchdndqwgbdauwn.supabase.co")!
    static let publishableKey = "sb_publishable_QNJvgn86W_1Jfb08lFzCJQ_WtrIHXFd"

    static let client: SupabaseClient = {
        let encoder = PostgrestClient.Configuration.jsonEncoder
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601

        let decoder = PostgrestClient.Configuration.jsonDecoder
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601

        return SupabaseClient(
            supabaseURL: url,
            supabaseKey: publishableKey,
            options: SupabaseClientOptions(
                db: .init(encoder: encoder, decoder: decoder)
            )
        )
    }()
}
