// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard;

import android.app.Activity;
import android.content.ClipData;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.provider.DocumentsContract;

/**
 * Öffnet Raidboard mit Rechten an zwei Ordnern, so wie die Dateiauswahl sie erteilt. Läuft im eigenen Prozess der
 * Test-App, und dort fehlt Kotlin, deshalb Java.
 */
public class GrantActivity extends Activity {
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        String authority = getPackageName() + ".documents";
        Uri kept = DocumentsContract.buildTreeDocumentUri(authority, "kept");
        ClipData folders = ClipData.newRawUri(null, kept);
        folders.addItem(new ClipData.Item(DocumentsContract.buildTreeDocumentUri(authority, "other")));
        Intent intent = new Intent().setClassName(getIntent().getStringExtra("app"), "io.github.phil1998n.raidboard.MainActivity");
        intent.setClipData(folders);
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION | Intent.FLAG_GRANT_PREFIX_URI_PERMISSION);
        startActivity(intent);
        finish();
    }
}
