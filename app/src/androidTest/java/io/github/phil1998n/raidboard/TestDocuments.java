// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard;

import android.database.Cursor;
import android.database.MatrixCursor;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract.Document;
import android.provider.DocumentsProvider;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;

/** Ordner im Speicher der Test-App. Die Kennung eines Dokuments ist sein Pfad. */
public class TestDocuments extends DocumentsProvider {
    private File file(String id) {
        return new File(getContext().getFilesDir(), id);
    }

    @Override public boolean onCreate() {
        return true;
    }

    @Override public Cursor queryRoots(String[] projection) {
        return new MatrixCursor(new String[0]);
    }

    @Override public Cursor queryDocument(String id, String[] projection) {
        MatrixCursor cursor = new MatrixCursor(new String[] {Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME});
        cursor.addRow(new Object[] {id, file(id).getName()});
        return cursor;
    }

    @Override public Cursor queryChildDocuments(String id, String[] projection, String order) {
        return new MatrixCursor(new String[0]);
    }

    @Override public boolean isChildDocument(String parent, String id) {
        return id.startsWith(parent + "/");
    }

    @Override public String createDocument(String parent, String type, String name) throws FileNotFoundException {
        String id = parent + "/" + name;
        file(parent).mkdirs();
        try {
            file(id).createNewFile();
        } catch (IOException e) {
            throw new FileNotFoundException(e.getMessage());
        }
        return id;
    }

    @Override public void deleteDocument(String id) {
        file(id).delete();
    }

    @Override public ParcelFileDescriptor openDocument(String id, String mode, CancellationSignal signal) throws FileNotFoundException {
        return ParcelFileDescriptor.open(file(id), ParcelFileDescriptor.parseMode(mode));
    }
}
