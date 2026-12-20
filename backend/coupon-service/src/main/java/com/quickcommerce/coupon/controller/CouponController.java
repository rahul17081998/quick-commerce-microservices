package com.quickcommerce.coupon.controller;

import com.quickcommerce.common.dto.ApiResponse;
import com.quickcommerce.common.enums.ApiResponseCode;
import com.quickcommerce.coupon.dto.request.RecordUsageRequest;
import com.quickcommerce.coupon.dto.request.ValidateCouponRequest;
import com.quickcommerce.coupon.dto.response.ApplicableCouponsResponse;
import com.quickcommerce.coupon.dto.response.CouponResponse;
import com.quickcommerce.coupon.dto.response.ValidateCouponResponse;
import com.quickcommerce.coupon.service.CouponService;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/coupons")
@RequiredArgsConstructor
public class CouponController {

    private final CouponService couponService;

    // Public — list active coupons (for frontend promo banner)
    @GetMapping("/active")
    public ResponseEntity<ApiResponse<List<CouponResponse>>> getActiveCoupons() {
        return ResponseEntity.ok(
                ApiResponse.ok(ApiResponseCode.ACTIVE_COUPONS_FETCHED.getMessage(),
                        couponService.getActiveCoupons()));
    }

    // Authenticated — best applicable coupons for a given cart total
    @GetMapping("/applicable")
    public ResponseEntity<ApiResponse<ApplicableCouponsResponse>> getApplicableCoupons(
            @RequestParam double cartTotal) {
        return ResponseEntity.ok(
                ApiResponse.ok("Applicable coupons fetched",
                        couponService.getApplicableCoupons(cartTotal)));
    }

    // Internal — validate coupon (called by cart-service via Feign, blocked at gateway)
    @PostMapping("/validate")
    public ResponseEntity<ValidateCouponResponse> validate(
            @Valid @RequestBody ValidateCouponRequest req) {
        return ResponseEntity.ok(couponService.validate(req));
    }

    // Internal — record coupon usage (called by order-service in Stage 5)
    @PostMapping("/usage")
    public ResponseEntity<ApiResponse<Void>> recordUsage(
            @Valid @RequestBody RecordUsageRequest req) {
        couponService.recordUsage(req);
        return ResponseEntity.ok(ApiResponse.ok(ApiResponseCode.COUPON_USAGE_RECORDED.getMessage()));
    }
}
