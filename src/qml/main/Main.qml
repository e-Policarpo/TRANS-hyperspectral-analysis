/*
 * T.R.A.N.S. - Tools for Research and Analysis for Nano Spectroscopy
 * Made by Eduarda Policarpo, with love 🩵🩷🤍🩷🩵
 * Contact: eduardapolicarpo.fisica@gmail.com
 * Date: December 2025
 * License: GPL
 */

import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import QtQuick.Window 2.15
import Qt.labs.platform 1.1 as Platform
import "../components"
import "../components/ToolCatalog.js" as ToolCatalog

ApplicationWindow {
    id: mainWindow
    objectName: "mainWindow"  // Used by child windows to find this window for theme colors
    visible: true
    width: 1400
    height: 900
    title: backend.projectReady ? "TRANS-QML - " + backend.projectName : "TRANS-QML - Hyperspectral Data Analysis"

    // Set to true once the user has confirmed they want to quit despite a
    // running operation. Lets the second onClosing pass through.
    property bool _forceClose: false

    // Close all child windows when main window closes
    onClosing: function(close) {
        // If a background worker is still running (e.g. a project save or a
        // long tool), closing immediately can hang the app or lose work.
        // Intercept and ask the user instead of accepting the close.
        if (backend.isBusy && !_forceClose) {
            close.accepted = false
            busyCloseDialog.open()
            return
        }
        closeAllWorkflowWindows()
        backend.closeAllWindows()
        close.accepted = true
    }

    // Project state
    property bool projectReady: backend.projectReady

    // Track open tool windows
    property var openTools: []
    property int currentTabIndex: 0

    // Pending map-load requests received before the lazy MapEditorWorkstation
    // finishes instantiating. Lifted from the StackLayout to the root window so
    // all backend signal handlers can reach them via the file-scoped `mainWindow`
    // id (signal handlers don't see properties declared on inner items).
    property string _pendingMapLoad: ""
    property string _pendingMapLoadById: ""
    property string _pendingLineScan: ""

    // One workspace tab. Declared once so the three stay identical, and so
    // the sizing rule lives in one place.
    //
    // The rule: a TabBar hands every button an EQUAL share of its width
    // unless the button sets a width of its own (QQuickTabBar only resizes
    // children whose width is not valid). With three tabs in a fixed 400 px
    // bar that was 133 px each — narrower than "Hyperspectral Analysis" — so
    // the name ran past its own background and the selection highlight
    // stopped short of it. Binding width to implicitWidth opts each tab out
    // of the share-out and sizes it to its own label plus the padding.
    component WorkspaceTab: TabButton {
        width: implicitWidth
        leftPadding: 22
        rightPadding: 22

        contentItem: Text {
            text: parent.text
            font.pixelSize: 14
            font.bold: parent.checked
            color: parent.checked ? accentPink : textMuted
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }

        background: Rectangle {
            // Fills the button, which now fills the name.
            color: parent.checked ? bgLight : "transparent"
            radius: 3
            Rectangle {
                visible: parent.parent.checked
                anchors.bottom: parent.bottom
                width: parent.width
                height: 2
                color: accentPink
            }
        }
    }

    // Show startup dialog on launch and apply saved color scheme
    Component.onCompleted: {
        var t0 = Date.now()
        // Apply saved color scheme from preferences
        applyColorScheme()
        console.log("[TIMING] applyColorScheme: " + (Date.now() - t0) + "ms")

        // Wire the global ``backend`` context property into WindowManager.
        // This Component.onCompleted runs in ApplicationWindow's scope, so
        // ``backend`` resolves to the context property, not WindowManager's
        // local one. The image/note window plumbing depends on this — see
        // openImageWindow/openNoteWindow in WindowManager.qml.
        toolWindowManager.appBackend = backend

        // Map editor backend is registered lazily when MapEditorWorkstation loads

        if (!backend.projectReady) {
            startupDialogLoader.active = true
        }
        console.log("[TIMING] Main.qml Component.onCompleted total: " + (Date.now() - t0) + "ms")
    }

    // Reactive tools list based on current tab, from the one catalog the
    // Tools menu is also built from (components/ToolCatalog.js). Tab
    // indices: 0=Spectral, 1=Hyperspectral; the Modeling tab is a
    // workstation and lists nothing.
    property var currentTools: ToolCatalog.toolsForTab(currentTabIndex)
    property var currentToolSections: ToolCatalog.sectionsForTab(currentTabIndex)


    // ========== COLOUR SCHEME ==========
    // The scheme itself lives in components/Theme.qml — a singleton, so it is
    // reachable without locating this window first. These twelve names (plus
    // successColor) stay published here because nine tool files and every
    // Tool* component still read them off `Window.window`; they are now
    // bindings rather than the source of truth, so they follow a live scheme
    // change without anything being assigned to them.
    //
    // The names are aliases in three places — accentPink holds the scheme's
    // accentPrimary, accentBlue its accentSecondary, accentPurple its
    // borderColor. See Theme.qml for the full map and why renaming them is a
    // separate pass.
    property color bgDark: Theme.bgDark
    property color bgDarker: Theme.bgDarker
    property color bgMedium: Theme.bgMedium
    property color bgLight: Theme.bgLight
    property color accentPink: Theme.accentPink
    property color accentBlue: Theme.accentBlue
    property color accentMagenta: Theme.accentMagenta
    property color accentPurple: Theme.accentPurple
    property color accentOrange: Theme.accentOrange
    property color textLight: Theme.textLight
    property color textMuted: Theme.textMuted
    property color borderColor: Theme.borderColor
    // New here: the schemes have always carried a `success` key and nothing
    // read it. Published so a child window can bind to it like the rest.
    property color successColor: Theme.successColor
    // …and the other two semantic keys, for the same reason. Every scheme has
    // carried `warning` and `error` all along; `error` was only ever readable
    // through the misnamed accentMagenta, and `warning` was readable nowhere,
    // which is why every amber in the tree is still a literal. Canvases bind
    // these three by meaning (good / marginal / bad), so they need names that
    // say what they mean.
    property color warningColor: Theme.warningColor
    property color errorColor: Theme.errorColor

    // ========== CONTROL PALETTE ==========
    // Qt Quick Controls that aren't explicitly styled (plain TextField,
    // ComboBox, Button, GroupBox titles …) fall back to Qt's default palette,
    // which follows the *system* appearance. On macOS in dark mode that paints
    // black text fields and dark buttons inside a light TRANS theme. Setting
    // the window palette makes the Basic style follow the scheme instead; it
    // propagates to every child item, so tools inherit it without each one
    // having to restyle its controls.
    palette.window: bgDark
    palette.windowText: textLight
    palette.base: bgDarker            // editable field background
    palette.alternateBase: bgMedium
    palette.text: textLight
    palette.button: bgLight
    palette.buttonText: textLight
    palette.highlight: accentPink     // selection
    palette.highlightedText: bgDark
    palette.placeholderText: textMuted
    palette.mid: borderColor
    palette.dark: bgDarker
    palette.light: bgLight
    palette.toolTipBase: bgMedium
    palette.toolTipText: textLight

    // ========== FONT SCALING ==========
    // Also the scheme's, also owned by Theme; republished here for the same
    // reason as the colours.
    property int fontSizeSmall: Theme.fontSizeSmall
    property int fontSizeMedium: Theme.fontSizeMedium
    property int fontSizeLarge: Theme.fontSizeLarge
    property int fontSizeHeader: Theme.fontSizeHeader
    property int fontSizeTitle: Theme.fontSizeTitle
    property string fontFamily: Theme.fontFamily
    property string fontFamilyMono: Theme.fontFamilyMono

    property int fontSizeXSmall: Theme.fontSizeXSmall
    property int fontSizeXLarge: Theme.fontSizeXLarge

    // Port-type colours for the workflow editor.
    //
    // Fixed, and deliberately so. A port's colour identifies its TYPE — a
    // dataset socket must never be mistakable for a map socket — and that has
    // to hold on all 22 schemes. This map used to theme four of the nine
    // (dataset from accentBlue, map from accentPurple, number from
    // accentMagenta, any from textMuted) and leave five fixed, which is only
    // guaranteed distinct on the scheme it was tuned for: under "Just Dark
    // Mode" `map` resolved to #555555, the same value as borderColor, and
    // `any` to #a3a3a3, the same value as textMuted — two ports painted the
    // colour of the chrome behind them.
    //
    // WorkflowWindow.safePortColors is the copy that is actually read; this
    // one is kept only because older saved layouts may still reach for it, and
    // the two must not disagree about what colour a `map` port is.
    readonly property var portColors: ({
        "dataset": "#5BCEFA",       // Cyan/Trans blue - spectral datasets
        "flat_data": "#FFD700",     // Gold/Yellow - flattened data
        "image": "#FF6B6B",         // Coral red - images
        "map": "#9B4F96",           // Purple - map data
        "table": "#2ECC71",         // Emerald green - table/DataFrame
        "number": "#E91E63",        // Pink/Magenta - numeric values
        "string": "#FF9800",        // Orange - text strings
        "intervals": "#00BCD4",     // Teal - interval lists
        "any": "#9E9E9E"            // Gray - any type (flexible)
    })

    // Hand the Theme singleton its source. Everything else about the scheme —
    // reading it, following colorSchemeChanged/fontChanged/preferencesLoaded,
    // republishing it — happens in Theme.qml, so this window no longer needs a
    // Connections block of its own. Idempotent; safe to call more than once.
    function applyColorScheme() {
        if (!backend || !backend.preferencesManager) {
            console.log("PreferencesManager not ready, Theme keeps its defaults")
            return
        }
        Theme.attach(backend.preferencesManager)
    }

    // Main background - binds to reactive bgDark
    color: bgDark

    // Menu bar
    menuBar: MenuBar {
        id: mainMenuBar
        background: Rectangle {
            color: bgDarker
            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: borderColor
            }
        }

        delegate: MenuBarItem {
            id: menuBarItem
            contentItem: Text {
                text: menuBarItem.text
                font.pixelSize: 14
                color: menuBarItem.enabled ? textLight : textMuted
                horizontalAlignment: Text.AlignLeft
                verticalAlignment: Text.AlignVCenter
                padding: 10
            }
            background: Rectangle {
                color: menuBarItem.highlighted ? bgLight : "transparent"
                radius: 3
            }
        }

        // T.R.A.N.S. application menu (macOS only - on Windows/Linux, items move to Help)
        Menu {
            id: appMenu
            title: "T.R.A.N.S."
            // NOT `visible:` -- on a Menu that means "pop up". Evaluated
            // before the menu is attached to the native menu bar, the
            // binding opened it as a modal popup and the app hung at launch
            // (QQuickMenu::setVisible -> NSMenu popUpMenu, 2026-11-13).
            // Off macOS the menu is simply taken out of the bar.
            Component.onCompleted: {
                if (Qt.platform.os !== "osx")
                    Qt.callLater(function() { mainMenuBar.removeMenu(appMenu) })
            }
            background: Rectangle {
                color: bgMedium
                border.color: borderColor
                border.width: 1
                radius: 4
            }
            delegate: MenuItem {
                id: transMenuItem
                contentItem: Text {
                    text: transMenuItem.text
                    font.pixelSize: 13
                    color: transMenuItem.enabled ? textLight : textMuted
                    leftPadding: 10
                    rightPadding: 10
                }
                background: Rectangle {
                    color: transMenuItem.highlighted ? accentPink : "transparent"
                    opacity: transMenuItem.highlighted ? 0.3 : 1
                    radius: 3
                }
            }
            MenuItem {
                text: "About T.R.A.N.S."
                onTriggered: aboutDialog.open()
            }
            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }
            MenuItem {
                text: "Preferences..."
                onTriggered: openPreferencesDialog()
            }
            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }
            MenuItem {
                text: "Quit T.R.A.N.S."
                onTriggered: Qt.quit()
            }
        }

        Menu {
            title: "File"
            background: Rectangle {
                color: bgMedium
                border.color: borderColor
                border.width: 1
            }
            delegate: MenuItem {
                id: fileMenuItem
                contentItem: Text {
                    text: fileMenuItem.text
                    font.pixelSize: 13
                    color: fileMenuItem.enabled ? textLight : textMuted
                    leftPadding: 10
                    rightPadding: 10
                }
                background: Rectangle {
                    color: fileMenuItem.highlighted ? accentBlue : "transparent"
                    opacity: fileMenuItem.highlighted ? 0.3 : 1
                }
            }
            MenuItem {
                text: "New Project..."
                onTriggered: projectStartupDialog.open()
            }
            MenuItem {
                text: "Open Project..."
                onTriggered: projectStartupDialog.open()
            }
            MenuItem {
                text: "Save Project"
                enabled: backend.projectReady
                onTriggered: backend.saveProjectFile("")
            }
            MenuItem {
                text: "Save Project As..."
                enabled: backend.projectReady
                onTriggered: saveProjectDialog.open()
            }
            MenuItem {
                text: "Close Project"
                enabled: backend.projectReady
                onTriggered: {
                    backend.closeProject()
                    projectStartupDialog.open()
                }
            }

            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }

            MenuItem {
                text: "Import Measurement..."
                enabled: backend.projectReady
                onTriggered: openLazyDialog(importMeasurementLoader)
            }
            MenuItem {
                text: "Import Image..."
                enabled: backend.projectReady
                onTriggered: importImageDialog.open()
            }
            // A curve from outside the project, taken as dI/dV as it is —
            // for refining a simulation against a spectrum that never went
            // through the pipeline. Also on the two confinement panels.
            MenuItem {
                text: "Import CSV as dI/dV..."
                enabled: backend.projectReady
                onTriggered: importDidvCsvDialog.open()
            }

            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }

            MenuItem {
                text: "New Table"
                onTriggered: backend.newTable()
            }
            MenuItem {
                text: "New Graph"
                onTriggered: backend.newPlot()
            }

            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }

            MenuItem {
                text: "Exit"
                onTriggered: Qt.quit()
            }
        }

        Menu {
            title: "Edit"
            background: Rectangle {
                color: bgMedium
                border.color: borderColor
                border.width: 1
            }
            delegate: MenuItem {
                id: editMenuItem
                contentItem: Text {
                    text: editMenuItem.text
                    font.pixelSize: 13
                    color: editMenuItem.enabled ? textLight : textMuted
                    leftPadding: 10
                    rightPadding: 10
                }
                background: Rectangle {
                    color: editMenuItem.highlighted ? accentBlue : "transparent"
                    opacity: editMenuItem.highlighted ? 0.3 : 1
                }
            }

            MenuItem {
                text: backend.undoManager ? backend.undoManager.undoText : "Undo"
                enabled: backend.undoManager ? backend.undoManager.canUndo : false
                onTriggered: backend.undoManager.undo()
            }

            MenuItem {
                text: backend.undoManager ? backend.undoManager.redoText : "Redo"
                enabled: backend.undoManager ? backend.undoManager.canRedo : false
                onTriggered: backend.undoManager.redo()
            }
        }

        Menu {
            id: toolsMenu
            title: "Tools"
            background: Rectangle {
                color: bgMedium
                border.color: borderColor
                border.width: 1
            }
            delegate: MenuItem {
                id: toolMenuItem
                contentItem: Text {
                    text: toolMenuItem.text
                    font.pixelSize: 13
                    color: toolMenuItem.enabled ? textLight : textMuted
                    leftPadding: 10
                    rightPadding: 10
                }
                background: Rectangle {
                    color: toolMenuItem.highlighted ? accentPink : "transparent"
                    opacity: toolMenuItem.highlighted ? 0.3 : 1
                }
            }

            // The tool entries come from components/ToolCatalog.js — the same
            // sections, in the same order, as the tool palette: grouped by
            // type and ordered by complexity, each section headed by a
            // disabled MenuItem (not a submenu, so per-tab visibility on
            // every entry keeps working). Saved workflows follow below: a
            // chain the user built that nobody had to code.
            Instantiator {
                id: toolEntriesInstantiator
                model: ToolCatalog.menuRows()
                delegate: MenuItem {
                    id: catalogItem
                    required property int index
                    required property var modelData
                    readonly property bool isHeader: modelData.kind === "header"
                    text: modelData.name
                    enabled: !isHeader
                    visible: modelData.tabs.indexOf(currentTabIndex) >= 0
                    height: visible ? implicitHeight : 0
                    contentItem: Text {
                        text: catalogItem.isHeader
                              ? "— " + catalogItem.modelData.name +
                                (catalogItem.modelData.level ? "  ·  " + catalogItem.modelData.level : "") + " —"
                              : catalogItem.modelData.name
                        font.pixelSize: catalogItem.isHeader ? 11 : 13
                        font.italic: catalogItem.isHeader
                        color: catalogItem.isHeader ? textMuted : textLight
                        leftPadding: catalogItem.isHeader ? 10 : 18
                        rightPadding: 10
                        topPadding: catalogItem.isHeader && !catalogItem.modelData.first ? 6 : 0
                    }
                    background: Rectangle {
                        color: catalogItem.highlighted && !catalogItem.isHeader ? accentPink : "transparent"
                        opacity: catalogItem.highlighted ? 0.3 : 1
                    }
                    onTriggered: if (!isHeader) openToolWindow(text)
                }
                // Instantiated before the saved-workflow entries, so the
                // catalog occupies the top of the menu in row order.
                onObjectAdded: function(index, object) {
                    toolsMenu.insertItem(index, object)
                }
                onObjectRemoved: function(index, object) {
                    toolsMenu.removeItem(object)
                }
            }
            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }
            MenuItem {
                text: "Saved workflows"
                enabled: false
                contentItem: Text {
                    text: "— Saved workflows —"
                    font.pixelSize: 11
                    font.italic: true
                    color: textMuted
                    leftPadding: 10
                }
            }

            // One entry per .flow in the project, each opening a runner that
            // asks which datasets to run it over — the same chain, over new
            // data, without opening the editor.
            Instantiator {
                id: savedWorkflowsInstantiator
                model: ListModel { id: savedWorkflowsModel }
                delegate: MenuItem {
                    id: savedWorkflowItem
                    required property int index
                    required property string name
                    required property string path
                    text: name
                    contentItem: Text {
                        text: savedWorkflowItem.name
                        font.pixelSize: 13
                        color: textLight
                        leftPadding: 10
                        rightPadding: 10
                    }
                    background: Rectangle {
                        color: savedWorkflowItem.highlighted ? accentPink : "transparent"
                        opacity: savedWorkflowItem.highlighted ? 0.3 : 1
                    }
                    onTriggered: openSavedWorkflowRunner(savedWorkflowItem.name,
                                                         savedWorkflowItem.path)
                }
                onObjectAdded: function(index, object) {
                    toolsMenu.insertItem(toolsMenu.count - 1, object)
                }
                onObjectRemoved: function(index, object) {
                    toolsMenu.removeItem(object)
                }
            }

            MenuItem {
                text: "(none saved yet)"
                enabled: false
                visible: savedWorkflowsModel.count === 0
                height: visible ? implicitHeight : 0
                contentItem: Text {
                    text: "(none yet — build one in the workflow editor)"
                    font.pixelSize: 11
                    color: textMuted
                    leftPadding: 10
                }
            }
        }

        Menu {
            id: workflowsMenu
            title: "Workflows"
            background: Rectangle {
                color: bgMedium
                border.color: borderColor
                border.width: 1
            }
            delegate: MenuItem {
                id: workflowMenuItem
                contentItem: Text {
                    text: workflowMenuItem.text
                    font.pixelSize: 13
                    color: workflowMenuItem.enabled ? textLight : textMuted
                    leftPadding: 10
                    rightPadding: 10
                }
                background: Rectangle {
                    color: workflowMenuItem.highlighted ? accentBlue : "transparent"
                    opacity: workflowMenuItem.highlighted ? 0.3 : 1
                }
            }
            MenuItem {
                text: "New Workflow..."
                onTriggered: openWorkflowWindow("New Workflow")
            }

            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }

            // Project workflows section
            MenuItem {
                text: "Project Workflows"
                enabled: false
                contentItem: Text {
                    text: "— Project Workflows —"
                    font.pixelSize: 11
                    font.italic: true
                    color: textMuted
                    leftPadding: 10
                }
            }

            Instantiator {
                id: projectWorkflowsInstantiator
                model: ListModel { id: projectWorkflowsModel }
                delegate: MenuItem {
                    id: workflowMenuItem
                    required property int index
                    required property string name
                    required property string path
                    required property string wid
                    required property bool loaded
                    text: name
                    contentItem: Text {
                        text: workflowMenuItem.name  // Use the required property directly
                        font.pixelSize: 13
                        color: textLight
                        leftPadding: 10
                        rightPadding: 10
                    }
                    background: Rectangle {
                        color: workflowMenuItem.highlighted ? accentBlue : "transparent"
                        opacity: workflowMenuItem.highlighted ? 0.3 : 1
                    }
                    onTriggered: openProjectWorkflow(workflowMenuItem.wid,
                                                     workflowMenuItem.path,
                                                     workflowMenuItem.name,
                                                     workflowMenuItem.loaded)
                }
                onObjectAdded: function(index, object) {
                    workflowsMenu.insertItem(workflowsMenu.count - 2, object)
                }
                onObjectRemoved: function(index, object) {
                    workflowsMenu.removeItem(object)
                }
            }

            MenuItem {
                text: "(No saved workflows)"
                enabled: false
                visible: projectWorkflowsModel.count === 0
            }

            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }

            MenuItem {
                text: "Load Workflow..."
                onTriggered: openLazyDialog(loadWorkflowLoader)
            }

            // A .flow from anywhere on disk: copied into the project's
            // workflows (the original is left alone) and opened in the editor.
            MenuItem {
                text: "Import Workflow (.flow)..."
                onTriggered: importWorkflowDialog.open()
            }

            MenuItem {
                text: "Refresh List"
                onTriggered: refreshProjectWorkflows()
            }

            onAboutToShow: {
                refreshProjectWorkflows()
            }
        }

        Menu {
            title: "Window"
            background: Rectangle {
                color: bgMedium
                border.color: borderColor
                border.width: 1
            }
            delegate: MenuItem {
                id: windowMenuItem
                contentItem: Text {
                    text: windowMenuItem.text
                    font.pixelSize: 13
                    color: windowMenuItem.enabled ? textLight : textMuted
                    leftPadding: 10
                    rightPadding: 10
                }
                background: Rectangle {
                    color: windowMenuItem.highlighted ? accentPink : "transparent"
                    opacity: windowMenuItem.highlighted ? 0.3 : 1
                }
            }
            MenuItem {
                text: "Toggle Project Browser"
                checkable: true
                checked: projectBrowser.visible
                onTriggered: {
                    projectBrowser.parent.visible = !projectBrowser.parent.visible
                }
                // Shortcut: Ctrl+B (will be added)
            }
            MenuItem {
                text: "Toggle Debug Console"
                checkable: true
                checked: debugConsole.visible
                onTriggered: {
                    debugConsole.visible = !debugConsole.visible
                }
                // Shortcut: Ctrl+D
            }

            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }

            MenuItem {
                text: "Save Layout..."
                onTriggered: openLazyDialog(saveLayoutLoader)
            }
            MenuItem {
                text: "Load Layout..."
                onTriggered: openLazyDialog(loadLayoutLoader)
            }
            MenuItem {
                text: "Reset Layout"
                onTriggered: {
                    if (backend && backend.dockManager) {
                        backend.dockManager.resetLayout()
                    }
                }
            }

            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }

            MenuItem {
                text: "Cascade Windows"
                enabled: openTools.length > 0
                onTriggered: toolWindowManager.cascadeWindows()
            }
            MenuItem {
                text: "Tile Windows"
                enabled: openTools.length > 0
                onTriggered: toolWindowManager.tileWindows()
            }

            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }

            MenuItem {
                text: "Open Tools"
                enabled: false
            }

            // Dynamic list of open tool windows
            Repeater {
                model: openTools
                delegate: MenuItem {
                    text: "  " + modelData.name
                    onTriggered: {
                        toolWindowManager.activateWindow(modelData.windowId)
                    }
                }
            }
        }

        Menu {
            title: "Help"
            background: Rectangle {
                color: bgMedium
                border.color: borderColor
                border.width: 1
            }
            delegate: MenuItem {
                id: helpMenuItem
                contentItem: Text {
                    text: helpMenuItem.text
                    font.pixelSize: 13
                    color: helpMenuItem.enabled ? textLight : textMuted
                    leftPadding: 10
                    rightPadding: 10
                }
                background: Rectangle {
                    color: helpMenuItem.highlighted ? accentPink : "transparent"
                    opacity: helpMenuItem.highlighted ? 0.3 : 1
                }
            }
            MenuItem {
                text: "Documentation (Coming Soon)"
                enabled: false
            }
            MenuSeparator {
                visible: Qt.platform.os !== "osx"
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }
            MenuItem {
                text: "Preferences..."
                visible: Qt.platform.os !== "osx"
                onTriggered: openPreferencesDialog()
            }
            MenuSeparator {
                contentItem: Rectangle {
                    implicitHeight: 1
                    color: borderColor
                }
            }
            MenuItem {
                text: "About"
                onTriggered: aboutDialog.open()
            }
        }
    }

    // Main content area with project browser
    SplitView {
        anchors.fill: parent
        orientation: Qt.Horizontal

        // Project Browser (left side)
        Rectangle {
            SplitView.minimumWidth: 200
            SplitView.preferredWidth: 280
            SplitView.maximumWidth: 400
            color: "transparent"

            ProjectBrowser {
                id: projectBrowser
                anchors.fill: parent

                // Datasets dragged out of the browser are offered to whatever
                // tool window sits under the cursor (hit-tested in global
                // coordinates, the same no-DropArea approach the tree uses).
                onDatasetsDragMoved: function(names, sceneX, sceneY) {
                    toolWindowManager.highlightDatasetDrop(names, sceneX, sceneY)
                }
                onDatasetsDropped: function(names, sceneX, sceneY) {
                    if (toolWindowManager.deliverDatasetDrop(names, sceneX, sceneY))
                        console.log("Dropped", names.length, "dataset(s) on a tool")
                }
            }
        }

        // Main workspace (right side)
        Item {
            SplitView.fillWidth: true

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                // Toolbar for workspace controls
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 40
                    color: bgMedium

                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 1
                        color: borderColor
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 5
                        spacing: 10

                        Text {
                            text: "Workspace"
                            font.pixelSize: 14
                            font.bold: true
                            color: textLight
                        }

                        Item { Layout.fillWidth: true }

                        // Tab selector (still useful for tool filtering)
                        TabBar {
                            id: tabBar
                            // Sized by its tabs, not the other way round.
                            // The minimum matters: the tabs now carry their
                            // own widths, so a layout squeeze would clip them
                            // rather than shrink them. The spacer to the left
                            // gives way instead.
                            Layout.preferredWidth: implicitWidth
                            Layout.minimumWidth: implicitWidth
                            spacing: 6
                            currentIndex: currentTabIndex
                            onCurrentIndexChanged: {
                                currentTabIndex = currentIndex
                                backend.currentTab = currentIndex
                                // Lazy-load MapEditorWorkstation on first switch to Hyperspectral tab
                                if (currentIndex === 1) {
                                    mapEditorLoader.ensureLoaded()
                                } else if (currentIndex === 2) {
                                    modelingLoader.ensureLoaded()
                                }
                            }

                            background: Rectangle {
                                color: bgMedium
                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    width: parent.width
                                    height: 1
                                    color: borderColor
                                }
                            }

                            WorkspaceTab { text: "Spectral Analysis" }
                            WorkspaceTab { text: "Hyperspectral Analysis" }
                            WorkspaceTab { text: "Modeling" }
                        }  // TabBar

                        // Workflow Editor button
                        Button {
                            text: "Workflow Editor"
                            onClicked: openWorkflowWindow("New Workflow")
                            contentItem: Text {
                                text: parent.text
                                font.pixelSize: fontSizeLarge
                                font.bold: true
                                font.family: fontFamily
                                color: parent.hovered ? textLight : textMuted
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            background: Rectangle {
                                color: parent.hovered ? bgLight : "transparent"
                                radius: 4
                                Rectangle {
                                    visible: parent.parent.hovered
                                    anchors.bottom: parent.bottom
                                    width: parent.width
                                    height: 2
                                    color: accentOrange
                                }
                            }
                        }
                    }  // RowLayout
                }  // Rectangle (toolbar)

        // Workspace container wrapper - constrains WindowManager to canvas area
        Item {
            id: workspaceContainer
            Layout.fillWidth: true
            Layout.fillHeight: true

        StackLayout {
            id: workspaceStack
            anchors.fill: parent
            // Tab indices: 0=Spectral, 1=Hyperspectral, 2=Modeling
            currentIndex: currentTabIndex

            // Unified Workspace (for Spectral Analysis tab)
            UnifiedWorkspace {
                id: workspace
                currentMode: "spectral"
                backend: backend
                workflowManager: backend ? backend.workflowManager : null

                // Panel visibility for Spectral Analysis mode
                showLeftPanel: true
                leftPanelWidth: 220
                showRightPanel: false
                showTopPanel: false
                showBottomPanel: false
                canvasZoomEnabled: false

                // Provide tool palette as left panel content
                standalonePaletteComponent: Component {
                    ToolPalettePanel {
                        tools: currentTools
                        sections: currentToolSections
                        onToolActivated: function(toolName) {
                            openToolWindow(toolName)
                        }
                    }
                }

                // Listen to backend tool open signals
                Connections {
                    target: backend
                    function onToolOpened(toolName) {
                        console.log("Tool opened signal received:", toolName)
                        // In future: create floating entity for the tool
                    }
                }

                // Handle canvas interactions
                onFloatingEntityAdded: function(entity) {
                    console.log("Floating entity added:", entity.id, entity.type)
                }

                onFloatingEntityRemoved: function(entityId) {
                    console.log("Floating entity removed:", entityId)
                }
            }

            // Map Editor Workstation (for Hyperspectral Analysis tab) — lazy loaded
            Loader {
                id: mapEditorLoader
                active: false  // Activated on first tab switch or map load
                source: ""
                property bool initialized: false

                function ensureLoaded() {
                    if (!active) {
                        source = "../map_editor/MapEditorWorkstation.qml"
                        active = true
                    }
                }

                onLoaded: {
                    if (!initialized && item) {
                        initialized = true
                        var mew = item
                        backend.setMapEditorBackend(mew.mapEditorBackend)
                        mew.linkDatasetsFromBackend(backend)

                        mew.spectrumRequested.connect(function(row, col) {
                            console.log("Spectrum requested at:", row, col)
                        })
                        mew.blockSelectionChanged.connect(function(count) {
                            console.log("Block selection changed:", count, "blocks")
                        })
                        mew.openSpectrumPlotRequested.connect(function(datasetName, spectra, forceNewWindow) {
                            console.log("Open spectrum plot requested:", datasetName, "with", spectra.length, "spectra")
                            if (!spectra) return

                            // Key the reused window by datasetName so distinct
                            // sources (e.g. "STS points · Forward/Backward/Mixed")
                            // each get their own window instead of clobbering one.
                            var ids = mainWindow.spectrumWindowIds
                            var wid = ids[datasetName]
                            var open = !forceNewWindow && wid
                                       && toolWindowManager.hasWindow(wid)

                            // An empty list means "nothing is selected any
                            // more" (Clear, or the last point toggled off):
                            // empty the window rather than leaving spectra of
                            // deselected points on screen. Never opens one.
                            if (spectra.length === 0) {
                                if (open) {
                                    toolWindowManager.updateGraphWindow(
                                        wid, "", [], "", "")
                                }
                                return
                            }

                            var curves = mainWindow.spectraToCurves(spectra)
                            var title = datasetName + " Spectra"
                            var xl = spectra[0].x_name || "X"
                            var yl = spectra[0].y_name || "Intensity"

                            if (open) {
                                toolWindowManager.updateGraphWindow(
                                    wid, title, curves, xl, yl)
                            } else {
                                wid = toolWindowManager.openGraphWindow(
                                    title, curves, xl, yl)
                                ids[datasetName] = wid
                                mainWindow.spectrumWindowIds = ids
                            }
                        })
                        mew.appendSpectrumCurvesRequested.connect(function(datasetName, spectra) {
                            if (!spectra || spectra.length === 0) return
                            var curves = mainWindow.spectraToCurves(spectra)
                            var ids = mainWindow.spectrumWindowIds
                            var wid = ids[datasetName]
                            if (wid && toolWindowManager.hasWindow(wid)
                                    && toolWindowManager.appendGraphCurves(wid, curves)) {
                                return
                            }
                            // No window yet (first selected point) — open one.
                            wid = toolWindowManager.openGraphWindow(
                                datasetName + " Spectra", curves,
                                spectra[0].x_name || "X",
                                spectra[0].y_name || "Intensity")
                            ids[datasetName] = wid
                            mainWindow.spectrumWindowIds = ids
                        })
                        mew.openMultiDatasetSpectraRequested.connect(function(datasetSpectraList, forceNewWindow) {
                            console.log("Open multi-dataset spectra requested:", datasetSpectraList.length, "datasets")
                            openMultiDatasetSpectra(datasetSpectraList, forceNewWindow || false)
                        })

                        // Process any pending operations (properties live on
                        // the root mainWindow so they're accessible from any
                        // backend signal handler — see comment near the
                        // declaration of _pendingMapLoad).
                        if (mainWindow._pendingMapLoad) {
                            mew.loadMap(mainWindow._pendingMapLoad)
                            mainWindow._pendingMapLoad = ""
                        }
                        if (mainWindow._pendingMapLoadById && mew.mapEditorBackend) {
                            mew.mapEditorBackend.loadMapById(mainWindow._pendingMapLoadById)
                            mainWindow._pendingMapLoadById = ""
                        }
                        if (mainWindow._pendingLineScan) {
                            mew.loadDatasetAsLineScan(mainWindow._pendingLineScan)
                            mainWindow._pendingLineScan = ""
                        }

                        console.log("MapEditorWorkstation lazy-loaded and initialized")
                    }
                }
            }

            // Convenience accessor (kept as a property for any inner QML
            // child that reads it via parent-chain). Signal handlers at the
            // ApplicationWindow level use ``mapEditorLoader.item`` directly,
            // because property lookup from JS functions doesn't traverse
            // up into nested items the way property bindings do.
            property var mapEditorWorkstation: mapEditorLoader.item

            // Modeling workstation — a potential you build, and the states it
            // holds. Lazy like the Map Editor: it is a whole second solver and
            // most sessions never open it.
            Loader {
                id: modelingLoader
                active: false
                source: ""
                property bool initialized: false

                function ensureLoaded() {
                    if (!active) {
                        source = "../modeling/ModelingWorkstation.qml"
                        active = true
                    }
                }

                onLoaded: {
                    if (!initialized && item) {
                        initialized = true
                        // The backend needs the app's worker: a 3-D solve is
                        // seconds to minutes and never runs on this thread.
                        if (item.modelingBackend && backend
                                && backend.setModelingBackend) {
                            backend.setModelingBackend(item.modelingBackend)
                        }
                    }
                }
            }

        }  // StackLayout

            // Embedded tool windows manager (overlays workspace canvas, not the tool palette)
            WindowManager {
                id: toolWindowManager
                visible: currentTabIndex === 0
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                anchors.left: parent.left
                anchors.leftMargin: {
                    if (currentTabIndex !== 0) return 0
                    if (!workspace.showLeftPanel) return 0
                    return workspace.leftCollapsed ? 32 : workspace.leftPanelWidth
                }
                // Backend is wired in ApplicationWindow's Component.onCompleted
                // (further up in this file). ``backend: backend`` doesn't
                // work because the RHS resolves to the local property,
                // and Component.onCompleted INSIDE WindowManager has the
                // same scoping issue.
                z: 50  // Above workspace content

                onWindowOpened: function(windowId, windowType) {
                    // Add to ProjectBrowser models
                    var info = toolWindowManager.getWindow(windowId)
                    var title = info ? info.title : windowId
                    if (windowType === "table") {
                        projectBrowser.addTableEntry(windowId, title)
                    } else if (windowType === "graph") {
                        projectBrowser.addGraphEntry(windowId, title)
                    }
                }

                onWindowClosed: function(windowId) {
                    // Remove from open tools tracking
                    var tools = openTools.slice()
                    for (var i = tools.length - 1; i >= 0; i--) {
                        if (tools[i].windowId === windowId) {
                            tools.splice(i, 1)
                            break
                        }
                    }
                    openTools = tools
                    // Also notify ProjectBrowser
                    projectBrowser.removeWindowEntry(windowId)
                }
            }
        }  // Item (workspaceContainer)

        // Debug Console (toggleable)
        DebugConsole {
            id: debugConsole
            Layout.fillWidth: true
            Layout.preferredHeight: 200
            Layout.minimumHeight: 100
            Layout.maximumHeight: 400
            visible: false  // Hidden by default, toggle with Ctrl+D
        }

        // Status bar
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            color: bgDarker

            Rectangle {
                anchors.top: parent.top
                width: parent.width
                height: 1
                color: borderColor
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: 5
                spacing: 10

                // Visual busy indicator
                BusyIndicator {
                    id: busyIndicator
                    Layout.preferredWidth: 20
                    Layout.preferredHeight: 20
                    visible: backend.isBusy
                    running: backend.isBusy

                    contentItem: Item {
                        implicitWidth: 20
                        implicitHeight: 20

                        Rectangle {
                            id: spinner
                            width: 16
                            height: 16
                            radius: 8
                            border.color: accentPink
                            border.width: 2
                            color: "transparent"
                            anchors.centerIn: parent

                            Rectangle {
                                width: 4
                                height: 4
                                radius: 2
                                color: accentPink
                                x: parent.width / 2 - 2
                                y: 2
                            }

                            RotationAnimation on rotation {
                                running: busyIndicator.running
                                loops: Animation.Infinite
                                from: 0
                                to: 360
                                duration: 1000
                            }
                        }
                    }
                }

                Text {
                    id: statusText
                    text: backend.status
                    Layout.fillWidth: true
                    color: backend.isBusy ? accentPink : textLight
                    font.pixelSize: 12
                    font.bold: backend.isBusy
                }

                ProgressBar {
                    id: progressBar
                    Layout.preferredWidth: 200
                    visible: value > 0 && value < 1
                    from: 0
                    to: 1
                    value: 0

                    background: Rectangle {
                        implicitWidth: 200
                        implicitHeight: 6
                        color: bgLight
                        radius: 3
                        border.color: borderColor
                        border.width: 1
                    }

                    contentItem: Item {
                        implicitWidth: 200
                        implicitHeight: 6

                        Rectangle {
                            width: progressBar.visualPosition * parent.width
                            height: parent.height
                            radius: 3
                            color: accentPink
                        }
                    }

                    Connections {
                        target: backend
                        function onProgressChanged(current, total, message) {
                            if (total > 0) {
                                progressBar.value = current / total
                            }
                        }
                    }
                }

                Text {
                    id: datasetText
                    // Reports how much is loaded, not just which dataset is
                    // active — it previously read "No data loaded" whenever
                    // nothing happened to be selected, even with a full
                    // project open. datasetCount is backed by an observable
                    // dict, so it follows imports, tool outputs and deletions.
                    readonly property int loadedCount: backend ? backend.datasetCount : 0
                    text: {
                        if (loadedCount === 0) return "No data loaded"
                        var n = loadedCount + (loadedCount === 1 ? " dataset" : " datasets")
                        return backend.activeDataset
                               ? backend.activeDataset + "  ·  " + n + " loaded"
                               : n + " loaded"
                    }
                    color: loadedCount > 0 ? accentBlue : textMuted
                    font.pixelSize: 12
                    elide: Text.ElideMiddle
                    Layout.maximumWidth: 380
                }
            }
        }
            }  // ColumnLayout
        }  // Item (Main workspace)
    }  // SplitView

    // About dialog
    Dialog {
        id: aboutDialog
        title: "About TRANS-QML"
        standardButtons: Dialog.Ok

        Label {
            text: "TRANS-QML\nHyperspectral Data Analysis Platform\n\nVersion " + updater.currentVersion +
                  " (" + updater.codeSource + ")\n\nResearch Software"
            horizontalAlignment: Text.AlignHCenter
        }
    }

    // Offered on startup when GitHub has a newer release
    // (src/backend/update_manager.py). Nothing is shown when offline.
    Connections {
        target: updater
        function onUpdateAvailable(version, notes, kind, page) {
            updateDialog.version = version
            updateDialog.notes = notes
            updateDialog.kind = kind
            updateDialog.stage = "offer"
            updateDialog.errorText = ""
            updateDialog.open()
        }
        function onInstalled(version, kind) {
            updateDialog.stage = "done"
            if (!updateDialog.opened) updateDialog.open()
        }
        function onFailed(message) {
            updateDialog.stage = "offer"
            updateDialog.errorText = message
        }
    }

    Dialog {
        id: updateDialog
        property string version: ""
        property string notes: ""
        property string kind: "code"   // code | app | page
        property string stage: "offer" // offer | done
        property string errorText: ""
        title: stage === "done" ? "Update installed" : "T.R.A.N.S. " + version + " is available"
        modal: true
        anchors.centerIn: Overlay.overlay
        width: 520
        closePolicy: updater.busy ? Popup.NoAutoClose : Popup.CloseOnEscape

        ColumnLayout {
            width: parent.width
            spacing: 8

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                visible: updateDialog.stage === "offer"
                text: "You have version " + updater.currentVersion + ". " + (
                      updateDialog.kind === "code"
                        ? "This update replaces only the program code (a small download); it is used the next time T.R.A.N.S. starts."
                      : updateDialog.kind === "app"
                        ? "This version needs a new copy of the app (a larger download). It replaces T.R.A.N.S. when you quit."
                        : "This release has no automatic download for this computer; Update opens its page.")
            }
            ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(220, notesLabel.implicitHeight + 8)
                visible: updateDialog.stage === "offer" && updateDialog.notes.length > 0
                clip: true
                Label {
                    id: notesLabel
                    width: updateDialog.availableWidth - 16
                    wrapMode: Text.Wrap
                    textFormat: Text.MarkdownText
                    text: updateDialog.notes
                    onLinkActivated: function(link) { Qt.openUrlExternally(link) }
                }
            }
            ProgressBar {
                Layout.fillWidth: true
                visible: updater.busy
                from: 0; to: 1
                value: updater.progress
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                visible: updateDialog.errorText.length > 0
                color: "#e06c5a"
                text: "Update failed: " + updateDialog.errorText
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                visible: updateDialog.stage === "done"
                text: updateDialog.kind === "app"
                    ? "T.R.A.N.S. " + updateDialog.version + " is downloaded. It replaces this copy when you quit; restart now to use it."
                    : "T.R.A.N.S. " + updateDialog.version + " is installed. Restart to use it — until then you keep working in " + updater.currentVersion + "."
            }
        }

        footer: DialogButtonBox {
            visible: !updater.busy
            Button {
                text: updateDialog.stage === "done" ? "Restart now" : "Update"
                // Mouse only: the dialog appears on its own, and a Return or
                // Space typed just then must not install or restart.
                focusPolicy: Qt.NoFocus
                DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole
            }
            Button {
                text: updateDialog.stage === "done" ? "Later" : "Keep current version"
                focusPolicy: Qt.NoFocus
                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
            }
            Button {
                visible: updateDialog.stage === "offer"
                text: "Skip this version"
                focusPolicy: Qt.NoFocus
                DialogButtonBox.buttonRole: DialogButtonBox.DestructiveRole
                onClicked: { updater.skipVersion(updateDialog.version); updateDialog.close() }
            }
        }
        onAccepted: {
            if (stage === "done") {
                updater.requestRelaunch()
                mainWindow.close()
            } else {
                errorText = ""
                updater.install()
                if (kind !== "page") open()   // stay open to show progress
            }
        }
        onRejected: if (stage === "offer") updater.dismiss()
    }

    // Shown when the user tries to close the app while a background worker
    // (project save, long-running tool, etc.) is still active.
    Dialog {
        id: busyCloseDialog
        title: "Operation in progress"
        modal: true
        anchors.centerIn: Overlay.overlay
        width: 440
        closePolicy: Popup.NoAutoClose

        Label {
            width: parent.width
            wrapMode: Text.Wrap
            text: "TRANS is still working on \"" + (backend ? backend.getCurrentOperation() : "") +
                  "\".\n\nQuitting now will cancel it and any unsaved work may be lost. " +
                  "You can keep working and try again once it finishes."
        }

        footer: DialogButtonBox {
            Button {
                text: "Keep Working"
                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
            }
            Button {
                text: "Cancel & Quit"
                DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole
            }
        }

        onRejected: close()
        onAccepted: {
            // Cancel the worker, mark force-close, then re-issue the close.
            backend.cancelAllOperations()
            mainWindow._forceClose = true
            close()
            Qt.callLater(function() { mainWindow.close() })
        }
    }

    // Backend connections
    Connections {
        target: backend

        function onToolOpened(toolName) {
            console.log("Tool opened:", toolName)
        }

        function onDataLoaded(datasetName) {
            console.log("Data loaded:", datasetName)
            statusText.text = "Loaded: " + datasetName

            // Refresh Map Editor datasets when new data is loaded (coalesced)
            mainWindow.scheduleMapEditorRelink()
        }

        function onToolCompleted(toolName, outputPath) {
            console.log("Tool completed:", toolName, "output:", outputPath)
            // Refresh Map Editor dataset links after tool completion
            mainWindow.scheduleMapEditorRelink()
        }

        function onErrorOccurred(title, message) {
            errorDialog.title = title
            errorDialog.text = message
            errorDialog.open()
        }

        function onProgressChanged(current, total, message) {
            progressDialog.current = current
            progressDialog.total = total
            progressDialog.message = message

            if (current === total) {
                progressDialog.close()
            } else if (!progressDialog.visible) {
                progressDialog.open()
            }
        }

        function onImageImported(mapName, filePath, mapId) {
            console.log("Image imported:", mapName, "from", filePath)
            tabBar.currentIndex = 1
            currentTabIndex = 1
            mapEditorLoader.ensureLoaded()
            var mew = mapEditorLoader.item
            if (mew) {
                mew.loadMap(filePath)
            } else {
                mainWindow._pendingMapLoad = filePath
            }
        }

        // Open a line scan / point-set dataset in the Hyperspectral tab.
        function onOpenInHyperspectralRequested(datasetName) {
            console.log("Open in Hyperspectral:", datasetName)
            tabBar.currentIndex = 1
            currentTabIndex = 1
            mapEditorLoader.ensureLoaded()
            var mew = mapEditorLoader.item
            if (mew) {
                mew.loadDatasetAsLineScan(datasetName)
            } else {
                mainWindow._pendingLineScan = datasetName
            }
        }

        function onLoadMapInEditor(mapPath) {
            console.log("Loading map in editor:", mapPath)
            tabBar.currentIndex = 1
            currentTabIndex = 1
            mapEditorLoader.ensureLoaded()
            var mew = mapEditorLoader.item
            if (mew) {
                if (mew.openMaps && mew.openMaps.length > 0) {
                    mew.forceCloseMap(mew.activeMapIndex)
                }
                mew.loadMap(mapPath)
            } else {
                mainWindow._pendingMapLoad = mapPath
            }
        }

        function onLoadMapInEditorById(mapId) {
            console.log("Loading in-memory map in editor: id=", mapId)
            tabBar.currentIndex = 1
            currentTabIndex = 1
            mapEditorLoader.ensureLoaded()
            var mew = mapEditorLoader.item
            if (mew && mew.mapEditorBackend) {
                if (mew.openMaps && mew.openMaps.length > 0) {
                    mew.forceCloseMap(mew.activeMapIndex)
                }
                mew.mapEditorBackend.loadMapById(mapId)
            } else {
                mainWindow._pendingMapLoadById = mapId
            }
        }
    }

    // Workflow manager connections
    Connections {
        target: backend ? backend.workflowManager : null

        function onWorkflowSaved(path) {
            console.log("Workflow saved:", path)
            refreshProjectWorkflows()
        }
    }

    // Error dialog
    Dialog {
        id: errorDialog
        property alias text: errorLabel.text
        standardButtons: Dialog.Ok
        modal: true
        width: 400

        Label {
            id: errorLabel
            width: parent.width - 40
            wrapMode: Text.Wrap
        }
    }

    // Progress dialog
    Dialog {
        id: progressDialog
        property int current: 0
        property int total: 1
        property string message: ""

        title: "Loading..."
        modal: true
        closePolicy: Popup.NoAutoClose
        width: 350

        ColumnLayout {
            width: parent.width - 40
            spacing: 10

            Label {
                text: progressDialog.message
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }

            ProgressBar {
                Layout.fillWidth: true
                from: 0
                to: progressDialog.total
                value: progressDialog.current
            }
        }
    }

    // Coalesced Map-Editor relink. Every import and every tool completion
    // wants the editor's dataset links refreshed, and that refresh walks the
    // whole dataset registry — so a queue of imports must not trigger one
    // full relink per import (that is what made batch Matrix imports get
    // slower and slower). Only runs if the editor has actually been loaded.
    Timer {
        id: mapEditorRelinkTimer
        interval: 250
        repeat: false
        onTriggered: {
            var mew = mapEditorLoader.item
            if (mew) mew.linkDatasetsFromBackend(backend)
        }
    }

    function scheduleMapEditorRelink() {
        if (mapEditorLoader.item)
            mapEditorRelinkTimer.restart()
    }

    // Functions
    function getToolsForCurrentTab() {
        // Reuse the reactive currentTools property
        return currentTools
    }

    // Tools usable from more than one tab must not yank the user back to
    // Spectral, and a tool with a plot needs more room than a form does.
    // Which saved workflow a runner window is about to be opened for. Set
    // immediately before the window is created and read by the runner on
    // completion; WindowManager owns the instantiation, so there is nowhere
    // to pass it directly.
    property string pendingWorkflowName: ""
    property string pendingWorkflowPath: ""

    // The geometry a solver window is about to be opened for, and the
    // measured energies it should be compared against. Same handoff as the
    // workflow runner's, for the same reason.
    property var pendingSolverParams: null
    property var pendingSolverTargets: []

    // "Simulate" on a designer candidate: the designer found the geometry
    // analytically, and the solver says what that geometry really gives.
    // Which window to open is the candidate's own model — and a 2D or 3D
    // candidate opens neither, because no solver here builds one.
    function openSolverForSpec(description) {
        if (!description || !description.ok) {
            // The status bar is the backend's, and this is exactly the kind
            // of thing it is for: the user asked for something the tools
            // cannot do, and the answer is a sentence, not a dialog.
            console.log("openSolverForSpec:", description ? description.error : "no candidate")
            if (backend) {
                backend.status = (description && description.error)
                                 ? description.error
                                 : "That candidate cannot be simulated here."
            }
            return false
        }
        mainWindow.pendingSolverParams = description.params
        mainWindow.pendingSolverTargets = description.targets || []
        openToolWindow(description.solver === "dot" ? "Quantum Dot Solver"
                                                    : "Quantum Well Solver")
        return true
    }

    property var multiTabTools: ({ "Confinement Analysis": true, "Spectral Features": true,
                                   "Confinement Dimensionality": true,
                                   "Line Scan Designer": true })
    property var toolWindowSizes: ({ "Confinement Analysis": { width: 1000, height: 700 },
                                     "Confinement Designer": { width: 1120, height: 760 },
                                     "Line Scan Designer": { width: 1080, height: 740 },
                                     "Quantum Well Solver": { width: 1000, height: 700 },
                                     "Quantum Dot Solver": { width: 1060, height: 720 },
                                     "Spectral Features": { width: 1020, height: 760 },
                                     "Multi-Peak Fitting": { width: 1000, height: 720 },
                                     "Unit Converter": { width: 900, height: 700 },
                                     "Map Generator": { width: 520, height: 720 },
                                     "Confinement Dimensionality": { width: 640, height: 780 } })

    function toolWindowSize(toolName) {
        return toolWindowSizes[toolName] || { width: 450, height: 550 }
    }

    function openToolWindow(toolName) {
        console.log("Opening tool:", toolName)

        // Switch to spectral analysis tab if not already there
        if (currentTabIndex !== 0 && !multiTabTools[toolName]) {
            tabBar.currentIndex = 0
        }

        // Map tool names to QML file paths
        var toolMap = {
            "1D FFT": "../tools/FFT1DTool.qml",
            "Curve Smoothing": "../tools/CurveSmoothingTool.qml",
            "Derivative Calculator": "../tools/DerivativeTool.qml",
            "Gradient Filter": "../tools/GradientTool.qml",
            // Renamed tools keep their file names; see the note atop each.
            "Curve Background Flattening": "../tools/CurveFittingTool.qml",
            "Integration Utility": "../tools/IntegrationTool.qml",
            "Map Generator": "../tools/MapGeneratorTool.qml",
            "Map Discretizer": "../tools/MapDiscretizerTool.qml",
            "Map Processing": "../tools/MapProcessingTool.qml",
            "Curve Plotting": "../tools/CurveAnalysisTool.qml",
            "Truncate Data": "../tools/TruncateTool.qml",
            "Confinement Analysis": "../tools/ConfinementAnalysisTool.qml",
            "Confinement Dimensionality": "../tools/ConfinementDimensionalityTool.qml",
            "Confinement Designer": "../tools/ConfinementDesignerTool.qml",
            "Line Scan Designer": "../tools/LineScanDesignerTool.qml",
            "Quantum Well Solver": "../tools/QuantumWellSolverTool.qml",
            "Quantum Dot Solver": "../tools/QuantumDotSolverTool.qml",
            "Spectral Features": "../tools/SpectralFeaturesTool.qml",
            "Filter Bad Data": "../tools/FilterBadDataTool.qml",
            "Cosmic Ray Filter": "../tools/CosmicRayFilterTool.qml",
            "Subtract Detector Background": "../tools/BackgroundSubtractionTool.qml",
            "Average Curves": "../tools/AverageCurvesTool.qml",
            "Unit Converter": "../tools/UnitConverterTool.qml",
            "Multi-Peak Fitting": "../tools/MultiPeakFitTool.qml"
        }

        var toolPath = toolMap[toolName] || "../tools/GenericToolUI.qml"
        var component = Qt.createComponent(toolPath)
        if (component.status === Component.Ready) {
            var size = toolWindowSize(toolName)
            var windowId = toolWindowManager.createToolWindow(toolName, component, {
                width: size.width,
                height: size.height
            })
            if (windowId) {
                var tools = openTools.slice()
                tools.push({ name: toolName, windowId: windowId })
                openTools = tools
            }
        } else if (component.status === Component.Error) {
            console.error("Error loading tool:", toolName, component.errorString())
        } else {
            // Component is still loading, wait for it
            component.statusChanged.connect(function() {
                if (component.status === Component.Ready) {
                    var size2 = toolWindowSize(toolName)
                    var wid = toolWindowManager.createToolWindow(toolName, component, {
                        width: size2.width,
                        height: size2.height
                    })
                    if (wid) {
                        var t = openTools.slice()
                        t.push({ name: toolName, windowId: wid })
                        openTools = t
                    }
                }
            })
        }
    }

    // Track the main spectrum plot window ID (reused for click-to-plot)
    property string mainSpectrumWindowId: ""
    // Per-source spectrum windows (datasetName → windowId), so e.g. the STS
    // dots' Forward / Backward / Mixed each reuse their own window.
    property var spectrumWindowIds: ({})

    // Expose the WindowManager so embedded table contents can create graph windows
    function getToolWindowManager() { return toolWindowManager }

    // Backend spectrum payloads ({x, y, title}) → graph-window curves.
    function spectraToCurves(spectra) {
        var curves = []
        for (var i = 0; i < spectra.length; i++) {
            curves.push({
                x: spectra[i].x,
                y: spectra[i].y,
                label: spectra[i].title || ("Spectrum " + (i + 1)),
                color: ""
            })
        }
        return curves
    }

    // Open spectra from multiple datasets at once
    function openMultiDatasetSpectra(datasetSpectraList, forceNewWindow) {
        // datasetSpectraList is array of {datasetName, spectra}
        if (datasetSpectraList.length === 0) return

        // Combine all spectra into curves
        var curves = []
        var combinedName = []
        for (var i = 0; i < datasetSpectraList.length; i++) {
            var ds = datasetSpectraList[i]
            combinedName.push(ds.datasetName)
            for (var j = 0; j < ds.spectra.length; j++) {
                var s = ds.spectra[j]
                curves.push({
                    x: s.x, y: s.y,
                    label: s.title || (ds.datasetName + " " + (j+1)),
                    color: ""
                })
            }
        }

        var title = combinedName.join(" + ") + " Spectra"
        var xl = datasetSpectraList[0].spectra[0].x_name || "X"
        var yl = datasetSpectraList[0].spectra[0].y_name || "Intensity"

        if (!forceNewWindow && mainSpectrumWindowId
                && toolWindowManager.hasWindow(mainSpectrumWindowId)) {
            toolWindowManager.updateGraphWindow(mainSpectrumWindowId, title, curves, xl, yl)
        } else {
            mainSpectrumWindowId = toolWindowManager.openGraphWindow(title, curves, xl, yl)
        }
    }

    // Track open workflow windows
    property var openWorkflowWindows: []

    // Create, register and show a WorkflowWindow. All workflow windows MUST
    // go through here so they are tracked in openWorkflowWindows (otherwise
    // they outlive the main window on shutdown).
    function _createWorkflowWindow(props) {
        var component = Qt.createComponent("../workflow/WorkflowWindow.qml")

        function instantiate() {
            var window = component.createObject(mainWindow, props)
            if (window) {
                openWorkflowWindows.push(window)
                window.closing.connect(function() {
                    var idx = openWorkflowWindows.indexOf(window)
                    if (idx >= 0) openWorkflowWindows.splice(idx, 1)
                })
                if (props.workflowId) {
                    window.refreshWorkflow()
                }
                window.show()
                console.log("Workflow window created successfully")
            } else {
                console.error("Failed to create workflow window object")
            }
            return window
        }

        if (component.status === Component.Ready) {
            return instantiate()
        } else if (component.status === Component.Error) {
            console.error("Error creating workflow window:", component.errorString())
        } else {
            console.log("Component loading... status:", component.status)
            component.statusChanged.connect(function() {
                if (component.status === Component.Ready) {
                    instantiate()
                } else if (component.status === Component.Error) {
                    console.error("Error creating workflow window:", component.errorString())
                }
            })
        }
        return null
    }

    function openWorkflowWindow(workflowName) {
        console.log("Opening workflow:", workflowName)
        return _createWorkflowWindow({
            workflowName: workflowName,
            workflowManager: backend.workflowManager,
            mainWin: mainWindow  // Pass main window for theme colors
        })
    }

    // Open an already-loaded workflow (e.g. from the Load Workflow dialog or
    // the Project Workflows menu) in a tracked, themed window.
    function openWorkflowWindowFromId(workflowId, workflowName) {
        console.log("Opening loaded workflow:", workflowName, "id:", workflowId)
        return _createWorkflowWindow({
            workflowId: workflowId,
            workflowName: workflowName,
            workflowManager: backend.workflowManager,
            mainWin: mainWindow  // Pass main window for theme colors
        })
    }

    // Every workflow the project has: the ones already loaded (restored
    // from the .hrt, imported, opened) and the .flow files not loaded yet.
    function refreshProjectWorkflows() {
        projectWorkflowsModel.clear()
        savedWorkflowsModel.clear()
        if (backend && backend.workflowManager) {
            var workflows = backend.workflowManager.getProjectWorkflows()
            for (var i = 0; i < workflows.length; i++) {
                projectWorkflowsModel.append({
                    name: workflows[i].name,
                    path: workflows[i].path || "",
                    wid: workflows[i].id || "",
                    loaded: !!workflows[i].loaded
                })
                // The same list under Tools, where clicking one runs it over
                // a dataset selection instead of opening the editor. The
                // runner reads the file, so only saved ones are offered.
                if (workflows[i].path)
                    savedWorkflowsModel.append({
                        name: workflows[i].name,
                        path: workflows[i].path
                    })
            }
        }
    }

    // Open a project workflow in a workflow window. A loaded one opens on
    // the workflow in memory (unsaved edits included); one known only as a
    // file is loaded first. If a window already shows it, that window comes
    // forward instead: two editors on one workflow would each overwrite the
    // other's changes.
    function openProjectWorkflow(wid, path, name, loaded) {
        if (!backend || !backend.workflowManager) return null
        var wm = backend.workflowManager
        var data = wid ? wm.getWorkflowData(wid) : null
        if (!loaded || !data || !data.id) {
            if (!path) return null
            wid = wm.loadWorkflow(path)
            if (!wid) return null
            data = wm.getWorkflowData(wid)
        }
        for (var i = 0; i < openWorkflowWindows.length; i++) {
            var w = openWorkflowWindows[i]
            if (w && w.workflowId === wid) {
                w.show(); w.raise(); w.requestActivate()
                return w
            }
        }
        return openWorkflowWindowFromId(wid, (data && data.name) ? data.name : name)
    }

    // A saved workflow is a composite tool nobody had to code: the runner
    // asks which datasets, and runs the chain with the parameters it was
    // saved with. Exposing those parameters is a separate feature.
    function openSavedWorkflowRunner(name, path) {
        var component = Qt.createComponent("../tools/SavedWorkflowRunner.qml")
        if (component.status !== Component.Ready) {
            console.error("SavedWorkflowRunner:", component.errorString())
            return
        }
        // WindowManager instantiates the content itself, so the runner reads
        // which workflow it is for off the application window — the same
        // handoff the editor's loadWorkflowLoader already uses.
        mainWindow.pendingWorkflowName = name
        mainWindow.pendingWorkflowPath = path
        toolWindowManager.createToolWindow(name, component, {
            width: 460,
            height: 540
        })
    }

    function closeAllWorkflowWindows() {
        console.log("Closing all workflow windows, count:", openWorkflowWindows.length)
        // Detach the list first: each close() fires the window's closing
        // handler, which splices openWorkflowWindows — iterating the live
        // array made openWorkflowWindows[i] undefined mid-loop and left
        // windows alive after the main window closed.
        var windows = openWorkflowWindows
        openWorkflowWindows = []
        for (var i = 0; i < windows.length; i++) {
            var w = windows[i]
            if (!w) continue
            try {
                w.visible = false
                w.close()
                w.destroy()
            } catch (e) {
                console.log("Error closing workflow window:", e)
            }
        }
    }

    // Dialogs — lazy loaded to reduce startup time
    Loader {
        id: importMeasurementLoader
        active: false
        source: "../dialogs/ImportMeasurementDialog.qml"
        property bool openOnLoad: false
        onLoaded: {
            item.anchors.centerIn = Overlay.overlay
            if (openOnLoad) { openOnLoad = false; item.open() }
        }
    }

    // Preferences Dialog — lazy loaded (1174 lines, only needed on user action)
    Loader {
        id: preferencesLoader
        active: false
        source: "../dialogs/PreferencesDialog.qml"
        property bool openOnLoad: false

        onLoaded: {
            item.anchors.centerIn = Overlay.overlay
            item.preferencesManager = backend.preferencesManager
            item.bgDark = Qt.binding(function() { return mainWindow.bgDark })
            item.bgMedium = Qt.binding(function() { return mainWindow.bgMedium })
            item.bgLight = Qt.binding(function() { return mainWindow.bgLight })
            item.textLight = Qt.binding(function() { return mainWindow.textLight })
            item.textMuted = Qt.binding(function() { return mainWindow.textMuted })
            item.borderColor = Qt.binding(function() { return mainWindow.borderColor })
            item.accentPink = Qt.binding(function() { return mainWindow.accentPink })
            item.accentBlue = Qt.binding(function() { return mainWindow.accentBlue })
            console.log("[TIMING] PreferencesDialog lazy-loaded")
            if (openOnLoad) {
                openOnLoad = false
                item.open()
            }
        }
    }

    function openPreferencesDialog() {
        if (preferencesLoader.item) {
            preferencesLoader.item.open()
        } else {
            preferencesLoader.openOnLoad = true
            preferencesLoader.active = true
        }
    }

    // Generic helper for lazy-loaded dialogs
    function openLazyDialog(loader) {
        if (loader.item) {
            loader.item.open()
        } else {
            loader.openOnLoad = true
            loader.active = true
        }
    }

    // Import a curve CSV as dI/dV. The dialect is sniffed on the Python
    // side (comma or semicolon, '.' or ',' decimals, header or none); the
    // numbers are taken at their word. A copy in the project's own dialect
    // lands in <outputs>/imported/.
    Platform.FileDialog {
        id: importDidvCsvDialog
        title: "Import a CSV as dI/dV spectra"
        nameFilters: ["CSV files (*.csv)", "All files (*)"]
        fileMode: Platform.FileDialog.OpenFile
        onAccepted: {
            var name = backend.importDidvCsv(file.toString())
            if (name) console.log("Imported CSV as dI/dV:", name)
        }
    }

    Platform.FileDialog {
        id: importWorkflowDialog
        title: "Import a workflow"
        nameFilters: ["Workflow files (*.flow)", "All files (*)"]
        fileMode: Platform.FileDialog.OpenFile
        onAccepted: importWorkflowFile(file.toString())
    }

    // Import a .flow and open it in a workflow window. Returns the window,
    // or null when the file could not be read (the backend says why).
    function importWorkflowFile(fileUrl) {
        if (!backend || !backend.workflowManager) return null
        var wm = backend.workflowManager
        var workflowId = wm.importWorkflow(fileUrl)
        if (!workflowId) return null
        var data = wm.getWorkflowData(workflowId)
        refreshProjectWorkflows()
        return openWorkflowWindowFromId(workflowId,
                                        (data && data.name) ? data.name : "Workflow")
    }

    // Import Image Dialog
    Platform.FileDialog {
        id: importImageDialog
        title: "Import Image"
        nameFilters: [
            "Image Files (*.tif *.tiff *.png *.jpg *.jpeg *.bmp *.gsf *.npy)",
            "TIFF Files (*.tif *.tiff)",
            "PNG Files (*.png)",
            "JPEG Files (*.jpg *.jpeg)",
            "Gwyddion Files (*.gsf)",
            "NumPy Files (*.npy)",
            "All Files (*)"
        ]
        fileMode: Platform.FileDialog.OpenFile

        onAccepted: {
            var path = file.toString()
            // file:///path -> /path (preserve leading slash for absolute paths)
            if (path.startsWith("file:///")) {
                path = path.substring(7)  // "file:///" is 7 chars, leaves "/path"
            } else if (path.startsWith("file://")) {
                path = path.substring(7)
            }
            console.log("Importing image:", path)
            backend.importImage(path)
        }
    }

    Loader {
        id: saveLayoutLoader
        active: false
        source: "../dialogs/SaveLayoutDialog.qml"
        property bool openOnLoad: false
        onLoaded: {
            item.anchors.centerIn = Overlay.overlay
            if (openOnLoad) { openOnLoad = false; item.open() }
        }
    }

    Loader {
        id: loadLayoutLoader
        active: false
        source: "../dialogs/LoadLayoutDialog.qml"
        property bool openOnLoad: false
        onLoaded: {
            item.anchors.centerIn = Overlay.overlay
            if (openOnLoad) { openOnLoad = false; item.open() }
        }
    }

    Loader {
        id: loadWorkflowLoader
        active: false
        source: "../dialogs/LoadWorkflowDialog.qml"
        property bool openOnLoad: false
        property string pendingPath: ""
        onLoaded: {
            item.anchors.centerIn = Overlay.overlay
            if (pendingPath) {
                var p = pendingPath; pendingPath = ""
                item.loadWorkflowFromFile(p)
            }
            if (openOnLoad) { openOnLoad = false; item.open() }
        }
    }

    // Project Startup Dialog — lazy loaded
    Loader {
        id: startupDialogLoader
        active: false
        source: "../dialogs/ProjectStartupDialog.qml"
        onLoaded: {
            item.anchors.centerIn = Overlay.overlay
            item.projectCreated.connect(function(projectPath, projectName) {
                console.log("Creating project:", projectName, "at", projectPath)
                backend.createProject(projectPath, projectName)
            })
            item.projectOpened.connect(function(projectPath, projectName) {
                console.log("Opening project:", projectName, "at", projectPath)
                backend.openProject(projectPath, projectName)
            })
            item.dialogCancelled.connect(function() {
                console.log("Project dialog cancelled, quitting...")
            })
            item.open()
        }
    }
    property var projectStartupDialog: startupDialogLoader.item

    // Close startup dialog whenever a project becomes ready
    Connections {
        target: backend
        function onProjectReadyChanged() {
            if (backend.projectReady && projectStartupDialog && projectStartupDialog.visible) {
                projectStartupDialog.close()
            }
            // Editors from the previous project reference workflows that were
            // just cleared in the backend — close them, then repopulate the
            // Workflows menu from the (new) project's workflows dir
            closeAllWorkflowWindows()
            if (backend.projectReady) {
                refreshProjectWorkflows()
            }
        }
    }

    // Overlay when no project is open (blocks interaction)
    Rectangle {
        id: noProjectOverlay
        anchors.fill: parent
        color: "#cc000000"
        visible: !backend.projectReady
        z: 1000

        MouseArea {
            anchors.fill: parent
            onClicked: {
                if (!projectStartupDialog || !projectStartupDialog.visible) {
                    startupDialogLoader.active = true
                    if (projectStartupDialog) projectStartupDialog.open()
                }
            }
        }

        Column {
            anchors.centerIn: parent
            spacing: 20

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "No Project Open"
                font.pixelSize: 24
                font.bold: true
                color: accentPink
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Click anywhere to open or create a project"
                font.pixelSize: 14
                color: textMuted
            }
        }
    }

    // Save Project As dialog
    Platform.FileDialog {
        id: saveProjectDialog
        title: "Save Project As"
        nameFilters: ["TRANS-QML Project (*.hrt)"]
        fileMode: Platform.FileDialog.SaveFile
        defaultSuffix: "hrt"

        onAccepted: {
            var path = file.toString()
            // file:///path -> /path (preserve leading slash for absolute paths)
            if (path.startsWith("file:///")) {
                path = path.substring(7)  // "file:///" is 7 chars, leaves "/path"
            } else if (path.startsWith("file://")) {
                path = path.substring(7)
            }
            console.log("Saving project to:", path)
            backend.saveProjectFile(path)
        }
    }

    // Large dataset confirmation dialog
    Dialog {
        id: largeDatasetDialog
        title: "Large Dataset Detected"
        modal: true
        width: 450
        standardButtons: Dialog.Yes | Dialog.No

        property string datasetName: ""
        property int numSpectra: 0
        property int numPoints: 0

        background: Rectangle {
            color: bgMedium
            border.color: accentPink
            border.width: 1
            radius: 5
        }

        contentItem: ColumnLayout {
            spacing: 15

            RowLayout {
                spacing: 10

                Rectangle {
                    width: 40
                    height: 40
                    radius: 20
                    color: "#FFB7C5"

                    Text {
                        anchors.centerIn: parent
                        text: "!"
                        color: bgDark
                        font.pixelSize: 24
                        font.bold: true
                    }
                }

                Text {
                    text: "Large Dataset"
                    color: textLight
                    font.pixelSize: 16
                    font.bold: true
                }
            }

            Text {
                text: "The dataset \"" + largeDatasetDialog.datasetName + "\" is large:"
                color: textLight
                font.pixelSize: 13
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }

            Rectangle {
                Layout.fillWidth: true
                height: 60
                color: bgDark
                radius: 5

                Column {
                    anchors.centerIn: parent
                    spacing: 5

                    Text {
                        text: largeDatasetDialog.numSpectra.toLocaleString() + " spectra"
                        color: accentBlue
                        font.pixelSize: 14
                        font.bold: true
                    }

                    Text {
                        text: largeDatasetDialog.numPoints.toLocaleString() + " data points each"
                        color: textMuted
                        font.pixelSize: 12
                    }
                }
            }

            Text {
                text: "Opening this dataset may take some time and use significant memory.\n\nDo you want to continue?"
                color: textMuted
                font.pixelSize: 12
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }
        }

        onAccepted: {
            backend.confirmOpenLargeDataset(datasetName)
        }

        onRejected: {
            backend.cancelOpenLargeDataset(datasetName)
        }
    }

    // Connection for large dataset signal
    Connections {
        target: backend

        function onLargeDatasetConfirmation(datasetName, numSpectra, numPoints) {
            largeDatasetDialog.datasetName = datasetName
            largeDatasetDialog.numSpectra = numSpectra
            largeDatasetDialog.numPoints = numPoints
            largeDatasetDialog.open()
        }
    }

    // ========== UNDO/REDO KEYBOARD SHORTCUTS ==========
    Shortcut {
        sequence: StandardKey.Undo
        onActivated: if (backend.undoManager && backend.undoManager.canUndo) backend.undoManager.undo()
    }

    Shortcut {
        sequence: StandardKey.Redo
        onActivated: if (backend.undoManager && backend.undoManager.canRedo) backend.undoManager.redo()
    }

    // ========== PROJECT STATE RESTORATION ==========
    Connections {
        target: backend

        function onProjectStateRestored(stateJson) {
            var state = JSON.parse(stateJson)
            // Restore graph windows
            if (state.graphs) {
                for (var i = 0; i < state.graphs.length; i++) {
                    var g = state.graphs[i]
                    toolWindowManager.createEnhancedGraphWindow(g.title || g.id || "Graph", {
                        curves: g.curves || [],
                        xLabel: g.xLabel,
                        yLabel: g.yLabel,
                        width: g.width,
                        height: g.height
                    })
                }
            }
            // Restore table windows. Field names match the save side
            // (`headers`, `dataRows`) — earlier code read `data` / `columns`
            // and silently restored empty tables.
            if (state.tables) {
                for (var j = 0; j < state.tables.length; j++) {
                    var t = state.tables[j]
                    var rows = t.dataRows || t.data || []
                    var cols = t.headers || t.columns || []
                    backend.restoreTableFromState(
                        t.title || t.id || "Table", rows, cols)
                }
            }
            // Restore image windows by id (image entities themselves were
            // already loaded from the .hrt by the time this signal fires).
            if (state.image_windows) {
                for (var k = 0; k < state.image_windows.length; k++) {
                    var iw = state.image_windows[k]
                    if (iw.imageId) {
                        toolWindowManager.openImageWindow(
                            iw.title || "Image", iw.imageId)
                    }
                }
            }
        }
    }

    // ========== EMBEDDED DATASET WINDOWS ==========
    Connections {
        target: backend

        function onOpenDatasetEmbedded(name, curves, xLabel, yLabel) {
            if (currentTabIndex !== 0) tabBar.currentIndex = 0
            // The window's stable dataset identity is the dataset name.
            toolWindowManager.openGraphWindow(name, curves, xLabel, yLabel, name)
        }

        // A dataset operation produced a derived result: overlay it onto the
        // source dataset's open graph window, or open a new window if the
        // source isn't currently shown.
        function onDisplayDerivedDataset(source, result, curves, xLabel, yLabel) {
            if (currentTabIndex !== 0) tabBar.currentIndex = 0
            var wid = toolWindowManager.findGraphWindowByDataset(source)
            if (wid) {
                toolWindowManager.addCurvesToGraphWindow(wid, curves)
            } else {
                toolWindowManager.openGraphWindow(result, curves, xLabel, yLabel, result)
            }
        }

        function onOpenTableEmbedded(title, tableModel) {
            if (currentTabIndex !== 0) tabBar.currentIndex = 0
            toolWindowManager.createEnhancedTableWindow(title, {tableModel: tableModel})
        }

        function onOpenImageEmbedded(title, imageId) {
            if (currentTabIndex !== 0) tabBar.currentIndex = 0
            toolWindowManager.openImageWindow(title, imageId)
        }

        function onOpenNoteEmbedded(title, body, source) {
            if (currentTabIndex !== 0) tabBar.currentIndex = 0
            toolWindowManager.openNoteWindow(title, body, source)
        }

        function onCollectWindowStatesRequested() {
            var states = toolWindowManager.getWindowStates()
            backend.setEmbeddedWindowStates(states)
        }
    }

    // ========== AUTOSAVE RECOVERY DIALOG ==========
    Dialog {
        id: recoveryDialog
        title: "Autosave Recovery"
        modal: true
        width: 450
        height: 220
        anchors.centerIn: Overlay.overlay

        property string autosavePath: ""
        property string mainPath: ""

        background: Rectangle {
            color: bgDark
            border.color: borderColor
            border.width: 1
            radius: 8
        }

        header: Rectangle {
            color: bgMedium
            height: 45
            radius: 8

            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: parent.radius
                color: parent.color
            }

            Text {
                anchors.centerIn: parent
                text: "Autosave Recovery"
                font.pixelSize: 16
                font.bold: true
                color: textLight
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 15
            spacing: 12

            Text {
                text: "A more recent autosave was found for this project."
                color: textLight
                font.pixelSize: 13
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }

            Text {
                text: "Would you like to recover from the autosave, or discard it and use the last manually saved version?"
                color: textMuted
                font.pixelSize: 12
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }
        }

        footer: Rectangle {
            color: bgMedium
            height: 55
            radius: 8

            Rectangle {
                anchors.top: parent.top
                width: parent.width
                height: 1
                color: borderColor
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 10

                Item { Layout.fillWidth: true }

                Button {
                    text: "Discard"
                    Layout.preferredWidth: 100

                    background: Rectangle {
                        color: parent.hovered ? bgLight : "transparent"
                        border.color: borderColor
                        radius: 4
                    }

                    contentItem: Text {
                        text: parent.text
                        color: textLight
                        font.pixelSize: 12
                        horizontalAlignment: Text.AlignHCenter
                    }

                    onClicked: {
                        backend.autosaveManager.discardAutosave(recoveryDialog.autosavePath)
                        recoveryDialog.close()
                    }
                }

                Button {
                    text: "Recover"
                    Layout.preferredWidth: 100

                    background: Rectangle {
                        color: parent.hovered ? accentPink : accentBlue
                        radius: 4
                    }

                    contentItem: Text {
                        text: parent.text
                        color: textLight
                        font.pixelSize: 12
                        font.bold: true
                        horizontalAlignment: Text.AlignHCenter
                    }

                    onClicked: {
                        backend.autosaveManager.recoverFromAutosave(recoveryDialog.autosavePath)
                        recoveryDialog.close()
                    }
                }
            }
        }
    }

    // Connection for autosave recovery
    Connections {
        target: backend.autosaveManager

        function onRecoveryAvailable(autosavePath, mainPath) {
            recoveryDialog.autosavePath = autosavePath
            recoveryDialog.mainPath = mainPath
            recoveryDialog.open()
        }
    }
}
