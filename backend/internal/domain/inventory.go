package domain

// Conserved verifies a batch without summing values that could overflow.
func (b Batch) Conserved() bool {
	left := b.DonatedQty
	for _, quantity := range []int64{b.Available, b.Reserved, b.InTransit, b.Delivered} {
		if quantity < 0 || quantity > left {
			return false
		}
		left -= quantity
	}
	return left == 0
}
