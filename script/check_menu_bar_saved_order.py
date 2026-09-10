#!/usr/bin/env python3
"""Regression for the production identity filter used when loading saved layout."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parent.parent
source = (root / 'OneBoard/Modules/MenuBarOrganizer/Engine/Thaw/MenuBar/MenuBarItems/LayoutSolver.swift').read_text()
def function(name):
    pos = source.index('func ' + name + '(')
    begin = source.rfind('\n', 0, pos) + 1
    end = source.index('{', pos)
    depth = 1
    cursor = end + 1
    while depth:
        depth += (source[cursor] == '{') - (source[cursor] == '}')
        cursor += 1
    return source[begin:cursor].replace('private static', 'static')
parts = [function(n) for n in ['namespace', 'titlePortion', 'titleWithoutInstanceIndex', 'isForeignEntryUnderOwnNamespace']]
fixture = '''import Foundation
enum MenuBarItemTag { enum Namespace { static let thaw = "com.oneboard.mac" } }
enum ControlItem { enum Identifier: String { case visible = "OneBoard.Main", hidden = "OneBoard.MenuOrganizer.Divider", alwaysHidden = "OneBoard.MenuOrganizer.Toggle" } }
enum LayoutSolver {
''' + '\n'.join(parts) + '''
}
let order = ["com.oneboard.mac:OneBoard.MacStatus", "com.oneboard.mac:OneBoard.Calendar", "com.oneboard.mac:OneBoard.Main", "com.apple.controlcenter:Bluetooth"]
let clean = order.filter { !LayoutSolver.isForeignEntryUnderOwnNamespace(identifier: $0) }
guard clean == order else { print("ORDER FAIL: startup pruning removed", Set(order).subtracting(clean)); exit(1) }
precondition(LayoutSolver.isForeignEntryUnderOwnNamespace(identifier: "com.oneboard.mac:WiFi"))
precondition(!LayoutSolver.isForeignEntryUnderOwnNamespace(identifier: "com.oneboard.mac:OneBoard.Calendar:2"))
print("ORDER PASS: host status items survive restart filtering in original order; foreign WiFi still rejected")
'''
with tempfile.TemporaryDirectory(prefix='oneboard-order-') as folder:
    path = Path(folder)
    (path / 'main.swift').write_text(fixture)
    subprocess.run(['swiftc', '-enable-bare-slash-regex', str(path / 'main.swift'), '-o', str(path / 'check')], check=True)
    subprocess.run([str(path / 'check')], check=True)
