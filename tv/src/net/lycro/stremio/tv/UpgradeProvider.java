package net.lycro.stremio.tv;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;

public final class UpgradeProvider extends ContentProvider {
    public boolean onCreate() { return true; }
    private File apk(Uri uri) {
        if (!"/upgrade.apk".equals(uri.getPath())) throw new IllegalArgumentException();
        return new File(getContext().getCacheDir(),"upgrade.apk");
    }
    public ParcelFileDescriptor openFile(Uri uri,String mode) throws FileNotFoundException {
        if (!"r".equals(mode)) throw new FileNotFoundException();
        return ParcelFileDescriptor.open(apk(uri),ParcelFileDescriptor.MODE_READ_ONLY);
    }
    public String getType(Uri uri) { apk(uri); return "application/vnd.android.package-archive"; }
    public Cursor query(Uri uri,String[] columns,String selection,String[] args,String order) {
        File file=apk(uri);
        MatrixCursor c=new MatrixCursor(columns==null ? new String[]{OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE} : columns);
        MatrixCursor.RowBuilder row=c.newRow();
        for (String column:c.getColumnNames()) {
            if (OpenableColumns.DISPLAY_NAME.equals(column)) row.add(file.getName());
            else if (OpenableColumns.SIZE.equals(column)) row.add(file.length());
            else row.add(null);
        }
        return c;
    }
    public int delete(Uri uri,String where,String[] args) { throw new UnsupportedOperationException(); }
    public Uri insert(Uri uri,ContentValues values) { throw new UnsupportedOperationException(); }
    public int update(Uri uri,ContentValues values,String where,String[] args) { throw new UnsupportedOperationException(); }
}
