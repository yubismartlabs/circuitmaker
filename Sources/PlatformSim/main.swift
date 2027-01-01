import Foundation

if CommandLine.arguments.contains("--simulation-host") {
    SimulationHost.run()
} else {
    PlatformSimApp.main()
}
