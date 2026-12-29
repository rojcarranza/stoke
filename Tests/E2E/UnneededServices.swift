import Foundation

/// The services a simulator the tests create starts without.
///
/// A new simulator indexes, syncs and renders for minutes after its first start. On a hosted Mac with 3 processors that
/// took over 800 s of processor time, and an edit's compile took over 160 s. Listed is each service that used at least
/// 1 s of it within 9 minutes, on iOS 27.0 or 27.2, and that neither the test app nor a test needs.
/// com.apple.sleepd is not listed: SpringBoard asks for it without a pause when it is missing.
enum UnneededServices {
    static let labels = Set(
        """
        PosterBoard chronod liveactivitiesd avatarsd
        searchd hybridsearchd corespotlightservice spotlightknowledged spotlightknowledged.updater fileindexerd
        siriactionsd siriinferenced siriknowledged assistant_cdmd assistant_service voicebankingd linkd suggestd
        intelligencecontextd intelligenceflowd intelligenceplatformd generativeexperiencesd modelcatalogd modelmanagerd
        parsecd parsec-fbf triald biomed routined
        appleaccountd amsaccountsd amsengagementd cdpd cloudd syncdefaultsd communicationtrustd familycircled ind
        FamilyControlsAgent ManagedSettingsAgent ScreenTimeSettingsAgent appprotectiond deviceaccessd featureaccessd
        apsd identityservicesd telephonyutilities.callservicesd rapportd sociallayerd peopled donotdisturbd
        email.maild icloudmailagent dataaccess.dataaccessd calaccessd remindd mobiletimerd businessservicesd
        SafariBookmarksSyncAgent Safari.passwordbreachd WebBookmarks.webbookmarksd
        assetsd photoanalysisd mediaanalysisd medialibraryd itunescloudd itunesstored storekitd assetsubscriptiond
        mobileassetd managedassetsd jetpackassetd accessibility.axassetsd ClipServices.clipserviced replicatord
        healthappd healthd fitcore fitnesscoachingd fitnessintelligenced activityawardsd activitysharingd
        homed homeeventsd weatherd geod navd Maps.mapssyncd findmy.findmylocated carkitd tvremoted gamed financed
        ap.adprivacyd ap.promotedcontentd diagnosticextensionsd
        wcd companionappd addressbooksyncd eventkitsyncd brook.brookcompaniond nanotimekitcompaniond nanoprefsyncd.2
        NPKCompanionAgent
        """.split(whereSeparator: \.isWhitespace).map { "com.apple.\($0)" })

    /// Has to run before the simulator's first start: launchd in the simulator reads the file as it starts. `launchctl
    /// disable` writes the same file, but only in a started simulator, and on a busy Mac it waited there for an hour.
    static func switchOff(in simulator: String) throws {
        try FileManager.default.createDirectory(at: folder(of: simulator), withIntermediateDirectories: true)
        let disabled = Dictionary(uniqueKeysWithValues: labels.map { ($0, true) })
        try PropertyListSerialization.data(fromPropertyList: disabled, format: .xml, options: 0)
            .write(to: folder(of: simulator).appendingPathComponent("disabled.plist"))
    }

    /// Where launchd in the simulator keeps its state, outside the simulator's own folder. No document of Apple names
    /// it; WebKit's test tools use it for the same purpose (Tools/Scripts/webkitpy/xcode/simulated_device.py).
    static func folder(of simulator: String) -> URL {
        URL(fileURLWithPath: "/private/var/tmp/com.apple.CoreSimulator.SimDevice.\(simulator)")
    }
}
