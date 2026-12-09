package com.jbtechnologies.jblaundry;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;

import java.io.File;
import java.io.FileNotFoundException;

public class ExportFileProvider extends ContentProvider {
    public static final String AUTHORITY = "com.jbtechnologies.jblaundry.files";

    @Override
    public boolean onCreate() {
        return true;
    }

    private File resolveExportFile(Uri uri) throws FileNotFoundException {
        if (getContext() == null || uri == null) {
            throw new FileNotFoundException("Invalid export URI");
        }
        String name = uri.getLastPathSegment();
        if (name == null || name.contains("..") || name.contains("/") || name.contains("\\")) {
            throw new FileNotFoundException("Invalid export file name");
        }
        File dir = new File(getContext().getCacheDir(), "exports");
        File target = new File(dir, name);
        if (!target.exists()) {
            throw new FileNotFoundException("Export file not found: " + name);
        }
        return target;
    }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder) {
        try {
            File file = resolveExportFile(uri);
            String[] cols = projection != null ? projection : new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
            String[] finalCols = new String[cols.length];
            Object[] values = new Object[cols.length];
            int count = 0;
            for (String col : cols) {
                if (OpenableColumns.DISPLAY_NAME.equals(col)) {
                    finalCols[count] = OpenableColumns.DISPLAY_NAME;
                    values[count++] = file.getName();
                } else if (OpenableColumns.SIZE.equals(col)) {
                    finalCols[count] = OpenableColumns.SIZE;
                    values[count++] = file.length();
                }
            }
            String[] trimmedCols = new String[count];
            Object[] trimmedVals = new Object[count];
            System.arraycopy(finalCols, 0, trimmedCols, 0, count);
            System.arraycopy(values, 0, trimmedVals, 0, count);
            MatrixCursor cursor = new MatrixCursor(trimmedCols, 1);
            cursor.addRow(trimmedVals);
            return cursor;
        } catch (Exception e) {
            return null;
        }
    }

    @Override
    public String getType(Uri uri) {
        String seg = uri != null ? uri.getLastPathSegment() : "";
        if (seg != null) {
            String lower = seg.toLowerCase();
            if (lower.endsWith(".xlsx")) {
                return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
            }
            if (lower.endsWith(".apk")) {
                return "application/vnd.android.package-archive";
            }
        }
        return "application/octet-stream";
    }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        File file = resolveExportFile(uri);
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
        return null;
    }

    @Override
    public int delete(Uri uri, String selection, String[] selectionArgs) {
        return 0;
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) {
        return 0;
    }
}
