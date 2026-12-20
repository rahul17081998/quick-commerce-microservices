package com.quickcommerce.order.controller;

import com.quickcommerce.common.dto.ApiResponse;
import com.quickcommerce.common.enums.ApiResponseCode;
import com.quickcommerce.order.dto.request.UpdateOrderStatusRequest;
import com.quickcommerce.order.dto.response.OrderResponse;
import com.quickcommerce.order.service.OrderService;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Sort;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/orders/admin")
@RequiredArgsConstructor
public class AdminOrderController {

    private final OrderService orderService;

    @GetMapping
    public ResponseEntity<ApiResponse<Page<OrderResponse>>> getAllOrders(
            @RequestHeader("X-User-Role") String role,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {
        requireAdmin(role);
        PageRequest pageable = PageRequest.of(page, size, Sort.by("createdAt").descending());
        return ResponseEntity.ok(ApiResponse.ok(
                ApiResponseCode.ORDERS_FETCHED.getMessage(),
                orderService.getAllOrders(pageable)));
    }

    @GetMapping("/{orderId}")
    public ResponseEntity<ApiResponse<OrderResponse>> getOrder(
            @RequestHeader("X-User-Role") String role,
            @PathVariable String orderId) {
        requireAdmin(role);
        return ResponseEntity.ok(ApiResponse.ok(
                ApiResponseCode.ORDER_FETCHED.getMessage(),
                orderService.getOrderAdmin(orderId)));
    }

    @PutMapping("/{orderId}/status")
    public ResponseEntity<ApiResponse<OrderResponse>> updateStatus(
            @RequestHeader("X-User-Role") String role,
            @PathVariable String orderId,
            @Valid @RequestBody UpdateOrderStatusRequest req) {
        requireAdmin(role);
        return ResponseEntity.ok(ApiResponse.ok(
                ApiResponseCode.ORDER_STATUS_UPDATED.getMessage(),
                orderService.updateStatus(orderId, req)));
    }

    private void requireAdmin(String role) {
        if (!"ADMIN".equalsIgnoreCase(role)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Admin access required");
        }
    }
}
