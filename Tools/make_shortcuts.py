"""Rebuild only the two app-facing shortcuts after a bundle ID or intent change.

The checked-in signed files already work with the default Xcode target.
This tool writes to a fresh output folder and never modifies the template exports.
"""
from argparse import ArgumentParser
from pathlib import Path
import plistlib
import re
import subprocess
from tempfile import TemporaryDirectory
from uuid import uuid4


def action(identifier, **parameters):
    parameters["UUID"] = str(uuid4()).upper()
    return {
        "WFWorkflowActionIdentifier": identifier,
        "WFWorkflowActionParameters": parameters,
    }


def intent(bundle, name, **parameters):
    descriptor = {
        "BundleIdentifier": bundle,
        "AppIntentIdentifier": name,
        "Name": "迹账",
    }
    return action(f"{bundle}.{name}", AppIntentDescriptor=descriptor, **parameters)


def output_of(source, name):
    return {
        "WFSerializationType": "WFTextTokenAttachment",
        "Value": {
            "Type": "ActionOutput",
            "OutputUUID": source["WFWorkflowActionParameters"]["UUID"],
            "OutputName": name,
        },
    }


def workflows(bundle):
    shot = action("is.workflow.actions.takescreenshot")
    image = output_of(shot, "截屏")
    yield "迹账截屏记账", [shot, intent(bundle, "ScreenshotIntent", image=image)], 59769
    current = action("is.workflow.actions.getcurrentlocation")
    location = output_of(current, "当前位置")
    yield "迹账记录位置", [current, intent(bundle, "MarkPlaceIntent", location=location)], 59768


def sign(name, actions, icon, destination):
    workflow = {
        "WFWorkflowActions": actions,
        "WFWorkflowClientVersion": "5037.0.19",
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 463140863, "WFWorkflowIconGlyphNumber": icon},
        "WFWorkflowInputContentItemClasses": ["WFImageContentItem"],
        "WFQuickActionSurfaces": [],
        "WFWorkflowTypes": [],
        "WFWorkflowOutputContentItemClasses": [],
        "WFWorkflowImportQuestions": [],
    }
    with TemporaryDirectory() as folder:
        raw = Path(folder) / (name + ".shortcut")
        raw.write_bytes(plistlib.dumps(workflow, fmt=plistlib.FMT_BINARY, sort_keys=False))
        output = destination / raw.name
        subprocess.run(
            ["/usr/bin/shortcuts", "sign", "--mode", "anyone", "--input", raw, "--output", output],
            check=True,
        )
        print(output)


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", default="app.traceledger.ios")
    parser.add_argument("--output", type=Path, required=True, help="New directory for signed files")
    parser.add_argument("--location-only", action="store_true", help="Only regenerate 迹账记录位置")
    args = parser.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", args.bundle):
        parser.error("Invalid bundle identifier")
    args.output.mkdir(parents=True, exist_ok=False)
    for name, actions, icon in workflows(args.bundle):
        if args.location_only and name != "迹账记录位置":
            continue
        sign(name, actions, icon, args.output)


if __name__ == "__main__":
    main()
