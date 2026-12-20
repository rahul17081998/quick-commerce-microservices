package com.quickcommerce.payment.controller;

import com.quickcommerce.common.dto.ApiResponse;
import com.quickcommerce.common.enums.ApiResponseCode;
import com.quickcommerce.payment.dto.request.PayRequest;
import com.quickcommerce.payment.dto.response.PaymentResponse;
import com.quickcommerce.payment.service.PaymentService;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

/**
 * Internal-only endpoints for order-service to call via Feign.
 * Protected by InternalRequestFilter (X-Internal-Secret required).
 */
@RestController
@RequestMapping("/payments/internal")
@RequiredArgsConstructor
public class PaymentController {

    private final PaymentService paymentService;

    @PostMapping("/pay")
    public ResponseEntity<ApiResponse<PaymentResponse>> pay(
            @Valid @RequestBody PayRequest req) {
        return ResponseEntity.ok(ApiResponse.ok(
                ApiResponseCode.PAYMENT_SUCCESS.getMessage(),
                paymentService.pay(req)));
    }

    @PostMapping("/refund/{orderId}")
    public ResponseEntity<ApiResponse<PaymentResponse>> refund(
            @PathVariable String orderId) {
        return ResponseEntity.ok(ApiResponse.ok(
                ApiResponseCode.REFUND_SUCCESS.getMessage(),
                paymentService.refund(orderId)));
    }
}
