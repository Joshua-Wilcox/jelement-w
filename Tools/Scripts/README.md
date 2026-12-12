# Scripts

## Check build space

Run `python3 Tools/Scripts/check_disk_space.py --growth-gib 4` before a wave expected to add 4 GiB. Supply extra cache paths as positional arguments. The script checks available space on each distinct volume and exits nonzero if the estimated growth would leave less than 40 GiB. It never removes files. See the [cleanup checklist](../../docs/beeper-parity.md#workspace-storage).

Run the preflight tests with `python3 -B -m unittest discover -s Tools/Scripts -p 'test_check_disk_space.py'`. The tests simulate capacity without filling a volume.

## Create screen templates
New screen flows are currently using the MVVM-Coordinator pattern. Run [Tools/Scripts/createScreen.sh](Tools/Scripts/createScreen.sh) to create a new screen and all its required dependencies.

Usage:
```
./createScreen.sh Folder MyScreenName
```

After that run `xcodegen` to regenerate the project.  

`createScreen.sh` script will create:

- `Folder` within the `/ElementX/Sources/Screens/`. Files inside will be named `MyScreenNameXxx`.
- `MyScreenNameScreenUITests.swift` within `UITests/Sources`
- `MyScreenNameViewModelTests.swift` within `UnitTests/Sources/Unit`

