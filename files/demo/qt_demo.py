#!/usr/bin/env python3
"""Small Qt Widgets demo for comparing Qt5 and Qt6 theming.

Run with:
    python3 qt_demo.py 6
    PYTHONPATH=<pyqt5 dir> python3 qt_demo.py 5
"""

import os
import sys

qt_major = sys.argv[1] if len(sys.argv) > 1 else "6"

if qt_major == "5":
    from PyQt5.QtCore import QT_VERSION_STR, qVersion
    from PyQt5.QtGui import QIcon
    from PyQt5.QtWidgets import (
        QApplication, QCheckBox, QComboBox, QHBoxLayout, QLabel, QLineEdit,
        QProgressBar, QPushButton, QSlider, QTabWidget, QTextEdit, QVBoxLayout,
        QWidget,
    )
    exec_name = "exec_"
else:
    from PyQt6.QtCore import QT_VERSION_STR, qVersion
    from PyQt6.QtGui import QIcon
    from PyQt6.QtWidgets import (
        QApplication, QCheckBox, QComboBox, QHBoxLayout, QLabel, QLineEdit,
        QProgressBar, QPushButton, QSlider, QTabWidget, QTextEdit, QVBoxLayout,
        QWidget,
    )
    exec_name = "exec"


class Demo(QWidget):
    def __init__(self):
        super().__init__()
        self.setWindowTitle(f"Qt {QT_VERSION_STR} Theme Demo")
        self.resize(500, 440)
        self.move(80 if qt_major == "5" else 650, 80)

        root = QVBoxLayout(self)

        heading = QLabel(f"Qt {QT_VERSION_STR}")
        font = heading.font()
        font.setPointSize(font.pointSize() + 7)
        font.setBold(True)
        heading.setFont(font)
        root.addWidget(heading)

        palette = app.palette()
        info = QLabel(
            f"platform: {app.platformName()}    style: {app.style().objectName()}\n"
            f"platform theme: {os.environ.get('QT_QPA_PLATFORMTHEME', '(unset)')}\n"
            f"icon theme: {QIcon.themeName() or '(none)'}\n"
            f"window {palette.window().color().name()}  base {palette.base().color().name()}  "
            f"text {palette.text().color().name()}  accent {palette.highlight().color().name()}"
        )
        root.addWidget(info)

        tabs = QTabWidget()

        controls = QWidget()
        box = QVBoxLayout(controls)
        box.addWidget(QPushButton("Primary button"))

        disabled = QPushButton("Disabled button")
        disabled.setEnabled(False)
        box.addWidget(disabled)

        entry = QLineEdit()
        entry.setPlaceholderText("Type something…")
        box.addWidget(entry)

        combo = QComboBox()
        combo.addItems(["Cutefish", "Adwaita", "MacTahoe"])
        box.addWidget(combo)

        check = QCheckBox("Use dark appearance")
        check.setChecked(True)
        box.addWidget(check)

        progress = QProgressBar()
        progress.setValue(65)
        box.addWidget(progress)

        slider = QSlider()
        slider.setValue(40)
        box.addWidget(slider)

        box.addStretch(1)
        tabs.addTab(controls, "Controls")

        text = QTextEdit()
        text.setPlainText(
            "The quick brown fox jumps over the lazy dog.\n\n"
            "This text area, the buttons and the fields all come from the same "
            "Qt Widgets style, so differences here are theme differences."
        )
        tabs.addTab(text, "Text")

        root.addWidget(tabs, 1)

        footer = QHBoxLayout()
        footer.addStretch(1)
        close = QPushButton("Close")
        close.clicked.connect(self.close)
        footer.addWidget(close)
        root.addLayout(footer)


app = QApplication([sys.argv[0]])
demo = Demo()
demo.show()

print(
    f"Qt {qVersion()} | platform={app.platformName()} | "
    f"style={app.style().objectName()} | "
    f"platform-theme={os.environ.get('QT_QPA_PLATFORMTHEME', '(unset)')} | "
    f"icon-theme={QIcon.themeName() or '(none)'}",
    flush=True,
)

sys.exit(getattr(app, exec_name)())
