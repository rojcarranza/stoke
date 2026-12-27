/// The main screen's stripe. A plain struct in a file of its own: code that uses it carries its size as a number the
/// compiler wrote, so stoke's tests can tell which build an edit was compiled against.
struct StripeStyle {
    var height = 40.0
}
