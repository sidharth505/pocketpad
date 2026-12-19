package com.pocketpad.app.ui;

import android.Manifest;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.widget.Button;
import android.widget.Toast;

import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.annotation.NonNull;
import androidx.appcompat.app.AppCompatActivity;
import androidx.camera.core.Camera;
import androidx.camera.core.CameraSelector;
import androidx.camera.core.ImageAnalysis;
import androidx.camera.core.ImageProxy;
import androidx.camera.core.Preview;
import androidx.camera.lifecycle.ProcessCameraProvider;
import androidx.camera.view.PreviewView;
import androidx.core.content.ContextCompat;

import com.google.common.util.concurrent.ListenableFuture;
import com.google.zxing.BinaryBitmap;
import com.google.zxing.MultiFormatReader;
import com.google.zxing.PlanarYUVLuminanceSource;
import com.google.zxing.Result;
import com.google.zxing.common.HybridBinarizer;
import com.pocketpad.app.R;
import com.pocketpad.app.net.Protocol;

import java.nio.ByteBuffer;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

/** CameraX + ZXing QR code scanner returning a validated pocketpad:// pairing URI. */
public class QrScanActivity extends AppCompatActivity {

    public static final String EXTRA_PAIRING_URI = "pairing_uri";

    private PreviewView previewView;
    private Button btnTorch;
    private ExecutorService cameraExecutor;
    private final MultiFormatReader qrReader = new MultiFormatReader();
    private final AtomicBoolean found = new AtomicBoolean(false);
    private Camera activeCamera;
    private boolean torchOn = false;

    private final ActivityResultLauncher<String> permissionLauncher = registerForActivityResult(
            new ActivityResultContracts.RequestPermission(),
            granted -> {
                if (granted) {
                    startCamera();
                } else {
                    Toast.makeText(this, "Camera permission required to scan QR code", Toast.LENGTH_LONG).show();
                    finish();
                }
            }
    );

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_qr_scan);

        previewView = findViewById(R.id.preview_view);
        btnTorch = findViewById(R.id.btn_torch);
        findViewById(R.id.btn_qr_close).setOnClickListener(v -> finish());

        btnTorch.setOnClickListener(v -> {
            if (activeCamera != null && activeCamera.getCameraInfo().hasFlashUnit()) {
                torchOn = !torchOn;
                activeCamera.getCameraControl().enableTorch(torchOn);
                btnTorch.setText(torchOn ? "Torch ON" : "Torch OFF");
            }
        });

        cameraExecutor = Executors.newSingleThreadExecutor();

        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA)
                == PackageManager.PERMISSION_GRANTED) {
            startCamera();
        } else {
            permissionLauncher.launch(Manifest.permission.CAMERA);
        }
    }

    private void startCamera() {
        ListenableFuture<ProcessCameraProvider> future = ProcessCameraProvider.getInstance(this);
        future.addListener(() -> {
            try {
                ProcessCameraProvider provider = future.get();
                Preview preview = new Preview.Builder().build();
                preview.setSurfaceProvider(previewView.getSurfaceProvider());

                ImageAnalysis analysis = new ImageAnalysis.Builder()
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .build();

                analysis.setAnalyzer(cameraExecutor, this::analyzeImage);

                provider.unbindAll();
                activeCamera = provider.bindToLifecycle(
                        this,
                        CameraSelector.DEFAULT_BACK_CAMERA,
                        preview,
                        analysis
                );
            } catch (Exception e) {
                Toast.makeText(this, "Camera unavailable: " + e.getMessage(), Toast.LENGTH_LONG).show();
                finish();
            }
        }, ContextCompat.getMainExecutor(this));
    }

    private void analyzeImage(@NonNull ImageProxy image) {
        if (found.get()) {
            image.close();
            return;
        }
        try {
            ImageProxy.PlaneProxy plane = image.getPlanes()[0];
            ByteBuffer buffer = plane.getBuffer();
            byte[] data = new byte[buffer.remaining()];
            buffer.get(data);

            int width = image.getWidth();
            int height = image.getHeight();
            int rowStride = plane.getRowStride();

            PlanarYUVLuminanceSource source = new PlanarYUVLuminanceSource(
                    data, rowStride, height, 0, 0, Math.min(width, rowStride), height, false
            );
            BinaryBitmap bitmap = new BinaryBitmap(new HybridBinarizer(source));
            Result result = qrReader.decode(bitmap);
            String text = result != null ? result.getText() : null;
            if (text != null && Protocol.parsePairingUri(text) != null && found.compareAndSet(false, true)) {
                runOnUiThread(() -> {
                    Intent out = new Intent();
                    out.putExtra(EXTRA_PAIRING_URI, text.trim());
                    setResult(RESULT_OK, out);
                    finish();
                });
            }
        } catch (Exception ignored) {
            // No QR code found in this frame
        } finally {
            qrReader.reset();
            image.close();
        }
    }

    @Override
    protected void onDestroy() {
        if (cameraExecutor != null) {
            cameraExecutor.shutdown();
        }
        super.onDestroy();
    }
}
