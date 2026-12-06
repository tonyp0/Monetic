# Shared simulator selection for scripts/test.sh and scripts/screenshots.sh.
# Source it from the repo root; it exits on failure and leaves DESTINATION set.
#
# Set DESTINATION to override the simulator, e.g.
#   DESTINATION='platform=iOS Simulator,name=iPhone 16,OS=18.0' scripts/test.sh

if [ -z "${DESTINATION:-}" ]; then
    # Pick the iPhone simulator on the newest iOS this Xcode can actually run.
    # `simctl list` can't be used for this: it also lists runtimes that belong
    # to other installed Xcodes, and its order isn't reliably by version.
    # Fields are matched by name, not position: their order and set (e.g. an
    # arch: field) differ between Xcode versions.
    #
    # Only the "Available destinations" section counts. Simulators whose iOS
    # runtime isn't installed are listed under "Ineligible destinations" with
    # an error: field, and picking one fails the run (an iPhone 18 Pro Max on
    # iOS 27 with no iOS 27 runtime, say). As a second check, the OS must also
    # be a runtime simctl says is installed and available.
    destinations=$(xcodebuild -showdestinations -project Monetic.xcodeproj -scheme Monetic 2>&1) || true
    runtimes=$(xcrun simctl list runtimes available 2>/dev/null \
        | sed -n 's/^iOS [^(]*(\([0-9.]*\) - .*/\1/p' | tr '\n' ' ')
    udid=$(printf '%s\n' "$destinations" \
        | awk -F', ' -v runtimes=" $runtimes" '
        /Available destinations/  { available = 1; next }
        /Ineligible destinations/ { available = 0; next }
        available && /platform:iOS Simulator/ && /name:iPhone/ && !/error:/ {
            id = ""; os = ""
            for (i = 1; i <= NF; i++) {
                f = $i; gsub(/^[{ \t]+|[} \t]+$/, "", f)
                if (f ~ /^id:/) id = substr(f, 4)
                if (f ~ /^OS:/) os = substr(f, 4)
            }
            if (id != "" && os != "" && index(runtimes, " " os " ")) print os, id
        }' \
        | sort -t. -k1,1n -k2,2n -k3,3n \
        | tail -n 1 \
        | cut -d' ' -f2)
    if [ -z "$udid" ]; then
        echo "No iPhone simulator with an installed iOS runtime was found."
        echo "Add one in Xcode → Window → Devices and Simulators, or install a runtime in Xcode → Settings → Components."
        # After an Xcode update, simulators can stay disabled until first-launch
        # setup runs. Only a hint: the check also fails on Macs whose simulators
        # work, so it mustn't stop a run on its own.
        if [ -z "${CI:-}" ] && ! xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
            echo "Xcode may not have finished its first-launch setup. Run:  sudo xcodebuild -runFirstLaunch   (or open Xcode once)"
        fi
        echo "Installed iOS runtimes: ${runtimes:-none}"
        echo "xcodebuild -showdestinations said:"
        printf '%s\n' "$destinations"
        exit 1
    fi
    DESTINATION="id=$udid"
fi
