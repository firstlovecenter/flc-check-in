import Foundation

public extension Error {
    /// The message to put on screen. System network errors can name the server, so never show
    /// `localizedDescription` itself.
    var userMessage: String {
        let ns = self as NSError
        if ns.domain == NSURLErrorDomain && ns.code != NSURLErrorCancelled {
            return "Couldn't connect. Check your internet connection and try again."
        }
        let text = localizedDescription
        let serverDetails = "(?i)(https?|wss?)://|supabase|amazonaws|<html|<!doctype|"
            + "violates |duplicate key|schema cache|syntax error|permission denied for|(?:relation|column) .+ does not exist"
        return text.range(of: serverDetails, options: .regularExpression) == nil
            ? text : "Something went wrong. Please try again."
    }
}
