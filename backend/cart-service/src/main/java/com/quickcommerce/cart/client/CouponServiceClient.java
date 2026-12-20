package com.quickcommerce.cart.client;

import com.quickcommerce.cart.client.dto.ValidateCouponRequest;
import com.quickcommerce.cart.client.dto.ValidateCouponResponse;
import com.quickcommerce.cart.client.fallback.CouponServiceFallback;
import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;

@FeignClient(name = "coupon-service", fallback = CouponServiceFallback.class)
public interface CouponServiceClient {

    @PostMapping("/coupons/validate")
    ValidateCouponResponse validate(@RequestBody ValidateCouponRequest req);
}
