package com.quickcommerce.coupon.repository;

import com.quickcommerce.coupon.entity.CouponUsage;
import org.springframework.data.mongodb.repository.MongoRepository;

import java.util.List;

public interface CouponUsageRepository extends MongoRepository<CouponUsage, String> {

    long countByCouponIdAndUserId(String couponId, String userId);

    List<CouponUsage> findByCouponId(String couponId);

    List<CouponUsage> findByUserId(String userId);
}
