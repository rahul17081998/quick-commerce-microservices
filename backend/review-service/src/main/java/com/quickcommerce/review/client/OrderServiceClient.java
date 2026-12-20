package com.quickcommerce.review.client;

import com.quickcommerce.review.client.dto.HasOrderedResponse;
import com.quickcommerce.review.config.FeignConfig;
import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;

@FeignClient(name = "order-service", configuration = FeignConfig.class)
public interface OrderServiceClient {

    @GetMapping("/orders/internal/has-ordered")
    HasOrderedResponse hasOrdered(@RequestParam String userId, @RequestParam String productId);
}
